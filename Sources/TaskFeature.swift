import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// The one launcher for every shortcut input field (task,
/// template, future task, signing reminder, notification tap):
/// input containing "://" is opened as a URL as-is, anything
/// else is run as a Shortcuts shortcut name.
enum TaskShortcutLauncher {
    static func run(_ input: String) {
        let input = input.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if input.contains("://") {
            // Open as-is; only when it is not a valid URL yet
            // (spaces, Japanese text in a query, ...) encode it.
            let url = URL(string: input) ?? input
                .addingPercentEncoding(
                    withAllowedCharacters: .urlQueryAllowed)
                .flatMap { URL(string: $0) }
            guard let url else { return }
            UIApplication.shared.open(url)
            return
        }
        guard let encoded = input.addingPercentEncoding(
                  withAllowedCharacters: .urlQueryAllowed),
              let url = URL(
                  string: "shortcuts://run-shortcut?name=\(encoded)")
        else { return }
        UIApplication.shared.open(url)
    }
}

/// Shared future-list repeat-preview day choices and default,
/// defined once in AppSettings. The default is used only when
/// no value has been saved yet, after a settings reset, or
/// when an older backup has no value; a saved choice is never
/// changed automatically.
enum FutureRepeatPreviewSettings {
    static var defaultDays: Int {
        AppSettings.defaultInt(.futureRepeatPreviewDays)
    }
    static var choices: [Int] {
        AppSettings.choices(.futureRepeatPreviewDays)
            .compactMap { Int($0.value) }
    }

    static func normalized(_ days: Int?) -> Int {
        guard let days, choices.contains(days) else {
            return defaultDays
        }
        return days
    }

    /// First day of the preview when the future list opens:
    /// the logical tomorrow. The chosen start day itself is
    /// not stored; every opening starts here again.
    static func defaultStartDay(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let logicalToday = DayBoundary.current
            .logicalDate(for: now)
        return calendar.date(
            byAdding: .day, value: 1, to: logicalToday)
            ?? logicalToday
    }
}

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


/// The one handling of a task's tag combination: a task
/// carries any number of task tags (none included), kept
/// trimmed, de-duplicated and, wherever the tag list order
/// is known, in tag-list order. The first entry is the one
/// older versions read through the single `tag` field, so
/// ordering by the tag list is what makes an older version
/// keep the topmost tag of the combination.
enum TaskTags {
    static func normalized(_ tags: [String]) -> [String] {
        var result: [String] = []
        for raw in tags {
            let name = raw.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if !name.isEmpty, name != "すべて", name != "なし",
               !result.contains(name) {
                result.append(name)
            }
        }
        return result
    }

    static func normalized(_ tag: String) -> [String] {
        normalized([tag])
    }

    /// The combination in tag-list order; names the list
    /// does not know (a deleted tag kept on a past task)
    /// keep their relative order behind the known ones.
    static func ordered(
        _ tags: [String], by order: [String]
    ) -> [String] {
        let rank = Dictionary(
            order.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first })
        return normalized(tags).enumerated().sorted {
            let left = rank[$0.element] ?? Int.max
            let right = rank[$1.element] ?? Int.max
            if left != right { return left < right }
            return $0.offset < $1.offset
        }.map(\.element)
    }

    /// Whether two combinations name the same set of tags,
    /// whatever order each is stored in.
    static func sameCombination(
        _ lhs: [String], _ rhs: [String]
    ) -> Bool {
        Set(normalized(lhs)) == Set(normalized(rhs))
    }

    /// One tag renamed inside a combination; merging into
    /// a tag already present leaves it once.
    static func replacing(
        _ old: String, with new: String, in tags: [String]
    ) -> [String] {
        normalized(tags.map { $0 == old ? new : $0 })
    }

    static func removing(
        _ removed: Set<String>, from tags: [String]
    ) -> [String] {
        normalized(tags).filter { !removed.contains($0) }
    }
}

// MARK: - Bounded photo cache

/// The one bounded in-memory cache shape for photo
/// stores (task photos and daily-note photos each hold
/// their own instance): at most the set limit of decoded
/// images per store, counted by decoded byte size, so
/// the two together hold at most about twice it. NSCache
/// evicts under pressure or past the limit, and an
/// evicted photo is simply read from its file again;
/// the files themselves are never deleted here.
/// Small displays cache a thumbnail decoded at the
/// display size instead of the full photo, so
/// scrolling a list of small photos does not keep
/// full-size images in memory; a larger display reads
/// its own size from the file. The limit is the one
/// 写真キャッシュの上限 setting (16 MB until set),
/// shared by both stores; changing it applies to the
/// live caches at once, no restart.
enum BoundedPhotoCache {
    /// The choices the setting offers, in MB.
    static let limitChoicesMB = [4, 8, 16, 32, 64]

    static var totalCostLimit: Int {
        let megabytes = AppSettings.int(.photoCacheLimitMB)
        let valid = limitChoicesMB.contains(megabytes)
            ? megabytes
            : AppSettings.defaultInt(.photoCacheLimitMB)
        return valid * 1024 * 1024
    }

    private static let registryLock = NSLock()
    private static var caches: [NSCache<NSString, AnyObject>] = []
    private static var defaultsObserver: NSObjectProtocol?

    static func make() -> NSCache<NSString, AnyObject> {
        let cache = NSCache<NSString, AnyObject>()
        cache.totalCostLimit = totalCostLimit
        registryLock.lock()
        caches.append(cache)
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default
                .addObserver(
                    forName: UserDefaults.didChangeNotification,
                    object: nil, queue: nil
                ) { _ in applyLimit() }
        }
        registryLock.unlock()
        return cache
    }

    /// Re-applies the setting to every live cache.
    /// Called when UserDefaults changes (the picker,
    /// a settings reset and a restore all write
    /// there), so the new limit holds immediately;
    /// NSCache evicts past it and evicted photos
    /// reload from file.
    private static func applyLimit() {
        let limit = totalCostLimit
        registryLock.lock()
        let live = caches
        registryLock.unlock()
        for cache in live where cache.totalCostLimit != limit {
            cache.totalCostLimit = limit
        }
    }

    /// Decoded byte size, the cache cost.
    static func cost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else {
            return Int(image.size.width * image.scale)
                * Int(image.size.height * image.scale) * 4
        }
        return cgImage.bytesPerRow * cgImage.height
    }

    static func image(
        in cache: NSCache<NSString, AnyObject>,
        key: String
    ) -> UIImage? {
        cache.object(forKey: key as NSString) as? UIImage
    }

    static func store(
        _ image: UIImage,
        in cache: NSCache<NSString, AnyObject>,
        key: String
    ) {
        cache.setObject(
            image, forKey: key as NSString,
            cost: cost(of: image))
    }

    /// Pixel size from the file header, without
    /// decoding the image.
    static func pixelSize(ofFileAt url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, nil),
            let properties =
                CGImageSourceCopyPropertiesAtIndex(
                    source, 0, nil) as NSDictionary?,
            let width = properties.object(
                forKey: kCGImagePropertyPixelWidth)
                as? NSNumber,
            let height = properties.object(
                forKey: kCGImagePropertyPixelHeight)
                as? NSNumber
        else { return nil }
        return CGSize(
            width: width.doubleValue,
            height: height.doubleValue)
    }

    /// Longest side, in pixels, a thumbnail needs so
    /// filling `displaySize` (points) at
    /// `displayScale` never upscales past the source:
    /// a wide photo in a square frame needs more than
    /// the frame's pixel size on its long side.
    static func thumbnailMaxPixelSize(
        sourcePixelSize: CGSize,
        displaySize: CGSize,
        displayScale: CGFloat
    ) -> Int {
        let sourceLong = max(
            sourcePixelSize.width, sourcePixelSize.height)
        guard sourceLong > 0,
              sourcePixelSize.width > 0,
              sourcePixelSize.height > 0
        else { return Int(sourceLong) }
        let needed = max(
            displaySize.width * displayScale
                * sourceLong / sourcePixelSize.width,
            displaySize.height * displayScale
                * sourceLong / sourcePixelSize.height)
        return max(1, min(
            Int(sourceLong), Int(needed.rounded(.up))))
    }

    /// Full-size image, cached by file name. File
    /// names are fresh UUIDs on every photo change in
    /// both stores, so a cached copy is never stale.
    static func fullImage(
        cache: NSCache<NSString, AnyObject>,
        fileName: String, fileURL: URL
    ) -> UIImage? {
        let key = "full|" + fileName
        if let cached = image(in: cache, key: key) {
            return cached
        }
        guard let data = try? Data(contentsOf: fileURL),
              let image = UIImage(data: data)
        else { return nil }
        store(image, in: cache, key: key)
        return image
    }

    /// The photo decoded at the size it is shown: a
    /// small list row caches only a small thumbnail,
    /// and a larger display reads its own size from
    /// the file. Same picture, same crop; only the
    /// decoded size held in memory differs.
    static func displayImage(
        cache: NSCache<NSString, AnyObject>,
        fileName: String, fileURL: URL,
        displaySize: CGSize, displayScale: CGFloat
    ) -> UIImage? {
        guard let sourceSize = pixelSize(ofFileAt: fileURL)
        else {
            return fullImage(
                cache: cache, fileName: fileName,
                fileURL: fileURL)
        }
        let maxPixelSize = thumbnailMaxPixelSize(
            sourcePixelSize: sourceSize,
            displaySize: displaySize,
            displayScale: displayScale)
        if maxPixelSize >= Int(max(
            sourceSize.width, sourceSize.height)) {
            return fullImage(
                cache: cache, fileName: fileName,
                fileURL: fileURL)
        }
        let key = "thumb|\(fileName)|\(maxPixelSize)"
        if let cached = image(in: cache, key: key) {
            return cached
        }
        guard let image = thumbnail(
            ofFileAt: fileURL, maxPixelSize: maxPixelSize)
        else {
            return fullImage(
                cache: cache, fileName: fileName,
                fileURL: fileURL)
        }
        store(image, in: cache, key: key)
        return image
    }

    /// Decodes only a thumbnail of the file, at most
    /// `maxPixelSize` on the long side.
    static func thumbnail(
        ofFileAt url: URL, maxPixelSize: Int
    ) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:
                true,
            kCGImageSourceCreateThumbnailWithTransform:
                true,
            kCGImageSourceThumbnailMaxPixelSize:
                maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage =
            CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Task photo store

/// Compressed copies of photos attached to task definitions. The
/// originals in the photo library are never modified. Files live in
/// the app container under Application Support/TaskPhotos and are
/// named with a fresh UUID on every change, so a changed photo never
/// shows a stale cached image. Saving never deletes photo files:
/// a photo can still be referenced by a deleted definition or a
/// frozen definition version, and files nothing references any
/// more are left for お掃除確認 (the undo-expiry prune in the store
/// also keeps every referenced file, deleted and frozen included).
enum TaskPhotoStore {
    private static let cache = BoundedPhotoCache.make()
    /// Files just written by the editor or an import, not yet
    /// referenced by a saved definition. Pruning skips these so a
    /// save that happens between writing the file and upserting the
    /// definition cannot delete the new photo. Protection is
    /// in-memory only: an orphan left by a killed app is left for
    /// お掃除確認, never deleted automatically.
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

    /// Keeps photo files alive while an undo bar is showing, so a
    /// deleted task can be restored with its photo. Protection is
    /// in-memory only; orphans are left for お掃除確認.
    static func protect(fileNames: Set<String>) {
        protectedLock.lock()
        protectedNames.formUnion(fileNames)
        protectedLock.unlock()
    }

    static func loadData(fileName: String?) -> Data? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return try? Data(contentsOf: fileURL(fileName))
    }

    /// Whether the photo file is there, without
    /// reading or decoding it.
    static func hasPhoto(fileName: String?) -> Bool {
        guard let fileName, !fileName.isEmpty
        else { return false }
        return FileManager.default.fileExists(
            atPath: fileURL(fileName).path)
    }

    static func loadImage(fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return BoundedPhotoCache.fullImage(
            cache: cache, fileName: fileName,
            fileURL: fileURL(fileName))
    }

    static func loadImage(
        fileName: String?, displaySize: CGSize,
        displayScale: CGFloat
    ) -> UIImage? {
        guard let fileName, !fileName.isEmpty
        else { return nil }
        return BoundedPhotoCache.displayImage(
            cache: cache, fileName: fileName,
            fileURL: fileURL(fileName),
            displaySize: displaySize,
            displayScale: displayScale)
    }

    /// Deletes every stored photo file outside `referenced`.
    /// Only called when an undo bar expires, with the full
    /// reference set (active and deleted definitions, frozen
    /// versions and templates); ordinary saves never prune.
    static func pruneUnreferenced(referenced: Set<String>) {
        protectedLock.lock()
        protectedNames.subtract(referenced)
        let keep = referenced.union(protectedNames)
        protectedLock.unlock()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var pruned = false
        for file in files where !keep.contains(file.lastPathComponent) {
            pruned = true
            try? FileManager.default.removeItem(at: file)
        }
        // Cached copies are keyed by size as well as
        // file name; dropping the whole bounded cache
        // on this rare prune is simpler than tracking
        // every size, and photos reload from file.
        if pruned { cache.removeAllObjects() }
    }
}

/// A task photo shown at a fixed size, cropped to fill.
struct TaskPhotoView: View {
    let fileName: String?
    /// Nil stretches to the available width.
    var width: CGFloat?
    var height: CGFloat
    var cornerRadius: CGFloat = 10
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = TaskPhotoStore.loadImage(
            fileName: fileName,
            displaySize: CGSize(
                width: width
                    ?? UIScreen.main.bounds.width,
                height: height),
            displayScale: displayScale) {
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

// DayBoundary lives in Shared/DayBoundaryShared.swift: the
// one logical-day judgement for the app and its surfaces.

// MARK: - Repeat kind

enum TaskRepeatKind: String, Codable, CaseIterable, Identifiable, Equatable {
    case once
    case daily
    /// The days of one registered 過ごし方, named by
    /// `RepeatSchedule.styleID`: 通常の日, 休みの日 and
    /// every added style are all held this one way. The
    /// older dedicated kinds no longer decode; such a
    /// repeat falls back to 1回だけ.
    case dayStyle
    case weekdays
    case weekends
    case weekly
    case monthly
    case monthlyWeekday
    /// The nth day of one registered 過ごし方 in the month,
    /// and that style's last day of the month, named by
    /// `RepeatSchedule.styleID` like `.dayStyle`, for
    /// 通常の日 and 休みの日 as well as added styles.
    case monthlyDayStyle
    case monthlyLastDayStyle
    case monthlyLastDay
    case yearly
    case everyDays
    case everyWeeks

    var id: String { rawValue }

    var label: String {
        switch self {
        case .once: return "1回だけ"
        case .daily: return "毎日"
        case .dayStyle: return "過ごし方"
        case .weekdays: return "平日（月〜金）"
        case .weekends: return "土日"
        case .weekly: return "曜日指定"
        case .monthly: return "毎月"
        case .monthlyWeekday: return "毎月第○曜日"
        case .monthlyDayStyle: return "過ごし方の○日目"
        case .monthlyLastDayStyle: return "過ごし方の最後の日"
        case .monthlyLastDay: return "月末"
        case .yearly: return "毎年○月○日"
        case .everyDays: return "○日ごと"
        case .everyWeeks: return "○週間ごと"
        }
    }

    /// Kinds that name one registered 過ごし方 through
    /// `RepeatSchedule.styleID`, 通常の日 and 休みの日
    /// included.
    var isDayStyleKind: Bool {
        switch self {
        case .dayStyle, .monthlyDayStyle, .monthlyLastDayStyle:
            return true
        default:
            return false
        }
    }

    /// Kinds whose days are decided by the 過ごし方 of each
    /// day (the registered periods plus Saturdays, Sundays
    /// and holidays). Judging them needs the registered
    /// periods, and they already land on a day of the named
    /// style, so the normal-day shift is not offered.
    var isDayKindBased: Bool {
        switch self {
        case .dayStyle,
             .monthlyDayStyle, .monthlyLastDayStyle:
            return true
        default:
            return false
        }
    }

    /// Kinds counted in months from the start day's month:
    /// they land only in every n-th month and share the
    /// month-interval range the editor offers.
    var isMonthlyKind: Bool {
        switch self {
        case .monthly, .monthlyWeekday, .monthlyDayStyle,
             .monthlyLastDayStyle, .monthlyLastDay:
            return true
        default:
            return false
        }
    }
    /// Whether this repeat names a 過ごし方 whose id is
    /// this device's own (an added style, a deleted one,
    /// or none chosen): such a repeat cannot be sent to
    /// another device, whose ids differ. 通常の日 and
    /// 休みの日 carry the same ids everywhere, so they
    /// travel like any other repeat.
    func namesDeviceLocalDayStyle(styleID: String?) -> Bool {
        guard isDayStyleKind else { return false }
        let styleID = normalizedRepeatStyleID(styleID)
        return styleID != DayKind.normal.rawValue
            && styleID != DayKind.rest.rawValue
    }
}

/// What happens when a scheduled day is not a normal day
/// (通常の日): keep that day, move to the next normal day, or
/// move back to the previous normal day. The default for
/// definitions saved before this setting existed is `.none`,
/// so existing tasks keep their current days.
enum TaskNormalDayShift: String, Codable, CaseIterable, Identifiable, Equatable {
    case none
    case forward
    case backward

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "ずらさない"
        case .forward: return "後ろへ"
        case .backward: return "前へ"
        }
    }

    /// Whether the shift choice is offered for a repeat kind.
    /// Kinds already defined by normal / rest days always land
    /// on such a day, so shifting them would change their
    /// meaning and the choice is not shown.
    static func isOffered(for kind: TaskRepeatKind) -> Bool {
        kind != .once && !kind.isDayKindBased
    }
}

/// Optional deadline for a task occurrence, relative to its
/// scheduled (logical) day. The basic state is no deadline.
enum TaskDeadlineKind: String, Codable, CaseIterable, Identifiable, Equatable {
    case none
    case endOfDay
    case time

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "なし"
        case .endOfDay: return "その日の終わり"
        case .time: return "その日の時刻"
        }
    }
}

/// Permission settings for adding tasks from outside the app: a
/// `mainichi-chotto://add-task?...` link and the Shortcuts action.
/// Each is allowed separately, both default to off, and each can
/// require the confirmation screen (the ordinary task editor) or
/// add immediately. The confirmation choice defaults to on when
/// permission is first granted.
enum TaskAddPermission {
    // Keys and initial values live in AppSettings; the
    // confirmation defaults differ from the share sheet's on
    // purpose (see the definitions there).
    static var linkAllowedKey: String {
        AppSettings.key(.linkTaskAddAllowed)
    }
    static var linkConfirmationKey: String {
        AppSettings.key(.linkTaskAddConfirmation)
    }
    static var shortcutAllowedKey: String {
        AppSettings.key(.shortcutTaskAddAllowed)
    }
    static var shortcutConfirmationKey: String {
        AppSettings.key(.shortcutTaskAddConfirmation)
    }
    /// A task definition waiting for the confirmation screen, stored
    /// as JSON so a Shortcut can hand it to the app.
    static let pendingConfirmationKey = "pocketLink.taskAdd.pendingConfirmation"

    static var linkAllowed: Bool {
        get { AppSettings.bool(.linkTaskAddAllowed) }
        set {
            AppSettings.set(.bool(newValue), for: .linkTaskAddAllowed)
        }
    }
    static var shortcutAllowed: Bool {
        get { AppSettings.bool(.shortcutTaskAddAllowed) }
        set {
            AppSettings.set(
                .bool(newValue), for: .shortcutTaskAddAllowed)
        }
    }
    static var linkConfirmation: Bool {
        // Unset means on (the AppSettings initial value):
        // granting permission starts with the confirmation
        // screen until the user turns it off.
        get { AppSettings.bool(.linkTaskAddConfirmation) }
        set {
            AppSettings.set(
                .bool(newValue), for: .linkTaskAddConfirmation)
        }
    }
    static var shortcutConfirmation: Bool {
        get { AppSettings.bool(.shortcutTaskAddConfirmation) }
        set {
            AppSettings.set(
                .bool(newValue), for: .shortcutTaskAddConfirmation)
        }
    }

    static func storePendingConfirmation(_ definition: TaskDefinition) {
        StoredJSON.save(
            definition, key: pendingConfirmationKey,
            defaults: .standard)
    }

    /// At most 3 additions per minute from each outside source
    /// (link / shortcut), so a page or automation repeatedly
    /// firing additions cannot flood the task list. Returns true
    /// and records the addition when a slot is available; further
    /// attempts within the minute return false and are ignored
    /// silently by the caller.
    static func claimRateLimitSlot(source: String, now: Date = Date()) -> Bool {
        let key = "pocketLink.taskAdd.rateLimit.\(source)"
        let defaults = UserDefaults.standard
        let recent = (defaults.array(forKey: key) as? [Double] ?? [])
            .filter { now.timeIntervalSince1970 - $0 < 60 }
        guard recent.count < 3 else {
            defaults.set(recent, forKey: key)
            return false
        }
        defaults.set(recent + [now.timeIntervalSince1970], forKey: key)
        return true
    }

    static func takePendingConfirmation() -> TaskDefinition? {
        let defaults = UserDefaults.standard
        let definition = StoredJSON.load(
            TaskDefinition.self, key: pendingConfirmationKey,
            defaults: defaults)
        defaults.removeObject(forKey: pendingConfirmationKey)
        return definition
    }
}

/// Japanese weekday label for a Calendar weekday value (1 = Sunday).
func taskWeekdayLabel(_ weekday: Int) -> String {
    let labels = ["日", "月", "火", "水", "木", "金", "土"]
    guard (1...7).contains(weekday) else { return "" }
    return labels[weekday - 1]
}

/// A repeat's 過ごし方 id as stored: trimmed, with a blank
/// value meaning none. Older data has no such field at all.
func normalizedRepeatStyleID(_ styleID: String?) -> String? {
    let trimmed = styleID?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return (trimmed?.isEmpty ?? true) ? nil : trimmed
}

/// The registered name of the 過ごし方 a repeat points at.
/// A logically deleted style keeps its record, so its name
/// still shows; an unknown id has no name to show.
func taskDayStyleName(styleID: String?) -> String? {
    guard let styleID = normalizedRepeatStyleID(styleID),
          let name = DayStyleStore.style(id: styleID)?.name,
          !name.isEmpty
    else { return nil }
    return name
}

/// One repeat choice, shared by the in-app repeat editor,
/// the task import file and the Shortcuts action. The
/// day-style kinds appear once per active 過ごし方
/// (通常の日 and 休みの日 included), named by that style;
/// every other kind appears once. Rows are the
/// same choice when kind and style match, whatever label
/// they were built with.
struct TaskRepeatOption: Identifiable, Hashable {
    var kind: TaskRepeatKind
    var styleID: String?
    var label: String

    var id: String { "\(kind.rawValue)|\(styleID ?? "")" }

    static func == (lhs: TaskRepeatOption,
                    rhs: TaskRepeatOption) -> Bool {
        lhs.kind == rhs.kind && lhs.styleID == rhs.styleID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(styleID)
    }

    static func label(kind: TaskRepeatKind,
                      styleName: String?) -> String {
        guard let styleName, !styleName.isEmpty else {
            return kind.label
        }
        switch kind {
        case .monthlyDayStyle:
            return "\(styleName)の○日目"
        case .monthlyLastDayStyle:
            return "\(styleName)の最後の日"
        default:
            return styleName
        }
    }

    /// The choices in the long-standing kind order. Every
    /// active 過ごし方 -- 通常の日, 休みの日 and the added
    /// styles alike -- appears in the same named-style
    /// form: its own row after 毎日, and its ○日目 /
    /// 最後の日 rows grouped by style in registration
    /// order, which keeps the rows that already existed
    /// in their relative order and puts 休みの日's new
    /// monthly rows between 通常の日's and the added
    /// styles'. A `current` choice naming a deleted or
    /// unknown style keeps its own row, so an editor
    /// opening on it shows it as it is instead of
    /// rewriting it; outside routes pass no current row,
    /// so only choices that can be saved are offered.
    static func options(
        current: TaskRepeatOption? = nil
    ) -> [TaskRepeatOption] {
        let styles = DayStyleStore.activeStyles()
        func styleOption(
            _ kind: TaskRepeatKind, _ style: DayStyle
        ) -> TaskRepeatOption {
            TaskRepeatOption(
                kind: kind, styleID: style.id,
                label: label(kind: kind,
                             styleName: style.name))
        }
        var options: [TaskRepeatOption] = [
            TaskRepeatOption(kind: .once, styleID: nil,
                             label: TaskRepeatKind.once.label),
            TaskRepeatOption(kind: .daily, styleID: nil,
                             label: TaskRepeatKind.daily.label)
        ]
        options += styles.map { styleOption(.dayStyle, $0) }
        for kind in [TaskRepeatKind.weekdays, .weekends,
                     .weekly, .monthly, .monthlyWeekday] {
            options.append(TaskRepeatOption(
                kind: kind, styleID: nil, label: kind.label))
        }
        for style in styles {
            options.append(
                styleOption(.monthlyDayStyle, style))
            options.append(
                styleOption(.monthlyLastDayStyle, style))
        }
        for kind in [TaskRepeatKind.monthlyLastDay, .yearly,
                     .everyDays, .everyWeeks] {
            options.append(TaskRepeatOption(
                kind: kind, styleID: nil, label: kind.label))
        }
        if let current, current.kind.isDayStyleKind,
           !options.contains(current) {
            // Keep the current row beside its own kind's
            // rows, after the active styles' rows of that
            // kind.
            let insertIndex = options.lastIndex {
                $0.kind == current.kind
            }.map { $0 + 1 } ?? options.count
            options.insert(current, at: insertIndex)
        }
        return options
    }
}

/// One-line repeat label shared by task definitions and templates.
/// `monthDay` carries the day of month for `.monthly` / `.yearly`,
/// the nth (1...4, 5 = last) for `.monthlyWeekday`, and the nth
/// day of the named style for `.monthlyDayStyle`; `weekdays` carries the
/// single weekday for `.monthlyWeekday`. `intervalValue` is the
/// interval for `.everyDays` / `.everyWeeks`, the month interval
/// for the monthly kinds (1 = every month), and the year
/// interval for `.yearly` (1 = every year). `yearMonth` is the
/// month for `.yearly`. `styleID` names the 過ごし方 for the
/// day-style kinds, shown by its registered name.
func taskRepeatText(kind: TaskRepeatKind, weekdays: [Int],
                    monthDay: Int, intervalValue: Int,
                    yearMonth: Int? = nil,
                    styleID: String? = nil,
                    normalDayShift: TaskNormalDayShift = .none) -> String {
    let monthPrefix = intervalValue > 1 ? "\(intervalValue)か月ごと" : "毎月"
    let base: String
    switch kind {
    case .once: base = "1回だけ"
    case .daily: base = "毎日"
    case .dayStyle:
        base = taskDayStyleName(styleID: styleID) ?? "過ごし方"
    case .weekdays: base = "平日"
    case .weekends: base = "土日"
    case .weekly:
        let names = weekdays.sorted().map(taskWeekdayLabel).joined(separator: "・")
        base = names.isEmpty ? "曜日指定" : names
    case .monthly: base = "\(monthPrefix)\(monthDay)日"
    case .monthlyWeekday:
        let nth = ["第一", "第二", "第三", "第四", "最終"]
        let index = min(max(monthDay, 1), 5) - 1
        let weekday = weekdays.sorted().first ?? 2
        base = "\(monthPrefix)\(nth[index])\(taskWeekdayLabel(weekday))曜日"
    case .monthlyDayStyle:
        let name = taskDayStyleName(styleID: styleID) ?? "過ごし方"
        base = intervalValue > 1
            ? "\(intervalValue)か月ごと\(name)の\(monthDay)日目"
            : "\(name)の\(monthDay)日目"
    case .monthlyLastDayStyle:
        let name = taskDayStyleName(styleID: styleID) ?? "過ごし方"
        base = intervalValue > 1
            ? "\(intervalValue)か月ごと\(name)の最後の日"
            : "\(name)の最後の日"
    case .monthlyLastDay:
        base = intervalValue > 1 ? "\(intervalValue)か月ごと月末" : "月末"
    case .yearly:
        let month = min(max(yearMonth ?? 1, 1), 12)
        base = intervalValue > 1
            ? "\(intervalValue)年ごと\(month)月\(monthDay)日"
            : "毎年\(month)月\(monthDay)日"
    case .everyDays: base = "\(intervalValue)日ごと"
    case .everyWeeks: base = "\(intervalValue)週間ごと"
    }
    switch normalDayShift {
    case .none: return base
    case .forward: return base + "・通常の日でなければ後ろへ"
    case .backward: return base + "・通常の日でなければ前へ"
    }
}

/// The repeat settings shared by tasks and reminders. Task
/// definitions and templates keep their existing stored fields and
/// expose them through this value, so their saved format does not
/// change; reminders store this value directly. Start and end are
/// logical days (see DayBoundary), not moments.
struct RepeatSchedule: Codable, Equatable {
    var kind: TaskRepeatKind
    var weekdays: [Int]
    var monthDay: Int
    var intervalValue: Int
    var yearMonth: Int?
    /// The 過ごし方 id for the day-style kinds. Optional so
    /// schedules saved before custom styles existed decode
    /// as naming none; kept as it is for other kinds, like
    /// the weekdays of a non-weekly kind.
    var styleID: String?
    var normalDayShiftRaw: String?
    /// Anchor day for interval counting. Kept even when the
    /// start date itself is blank (`hasScheduledDate == false`),
    /// so an every-n-days / n-months repeat still has the
    /// creation day to count from.
    var startDay: Date
    /// Nil (older data) or true means a start date is set;
    /// false means the start date field is blank. The anchor
    /// above is then the day the task was created / imported.
    var hasScheduledDate: Bool?
    var endDay: Date?

    init(kind: TaskRepeatKind = .once,
         weekdays: [Int] = [],
         monthDay: Int = 1,
         intervalValue: Int = 1,
         yearMonth: Int? = nil,
         styleID: String? = nil,
         normalDayShift: TaskNormalDayShift = .none,
         startDay: Date = DayBoundary.current.logicalDate(for: Date()),
         hasScheduledDate: Bool? = nil,
         endDay: Date? = nil) {
        self.kind = kind
        self.weekdays = Array(Set(weekdays.filter {
            (1...7).contains($0)
        })).sorted()
        self.monthDay = min(max(monthDay, 1), 31)
        self.intervalValue = max(intervalValue, 1)
        self.yearMonth = yearMonth.map { min(max($0, 1), 12) }
        self.styleID = normalizedRepeatStyleID(styleID)
        self.normalDayShiftRaw = normalDayShift == .none
            ? nil : normalDayShift.rawValue
        self.startDay = Calendar.current.startOfDay(for: startDay)
        self.hasScheduledDate = hasScheduledDate
        self.endDay = endDay.map {
            Calendar.current.startOfDay(for: $0)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, weekdays, monthDay, intervalValue, yearMonth
        case styleID, normalDayShiftRaw, startDay, hasScheduledDate
        case endDay
    }

    /// Tolerant decoding like the surrounding models: one bad
    /// field falls back on its own. Optional fields may be absent
    /// without being recorded as a decode problem.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = container.tolerant(
            TaskRepeatKind.self, forKey: .kind, default: .once,
            label: "繰り返しの種類")
        weekdays = Array(Set(container.tolerantIntArray(
            forKey: .weekdays, label: "繰り返しの曜日",
            range: 1...7))).sorted()
        monthDay = container.tolerantInt(
            forKey: .monthDay, default: 1,
            label: "繰り返しの日", range: 1...31)
        intervalValue = container.tolerantInt(
            forKey: .intervalValue, default: 1,
            label: "繰り返しの間隔", range: 1...Int.max)
        yearMonth = container.tolerantOptionalInt(
            forKey: .yearMonth, label: "繰り返しの月",
            range: 1...12)
        styleID = normalizedRepeatStyleID(container.tolerantOptional(
            String.self, forKey: .styleID,
            label: "繰り返しの過ごし方", recordMissing: false))
        normalDayShiftRaw = container.tolerantOptional(
            String.self, forKey: .normalDayShiftRaw,
            label: "繰り返しの通常の日へのずらし",
            recordMissing: false)
        startDay = Calendar.current.startOfDay(for: container.tolerant(
            Date.self, forKey: .startDay,
            default: DayBoundary.current.logicalDate(for: Date()),
            label: "繰り返しの開始日"))
        hasScheduledDate = container.tolerantOptional(
            Bool.self, forKey: .hasScheduledDate,
            label: "繰り返しの開始日の有無", recordMissing: false)
        endDay = container.tolerantOptional(
            Date.self, forKey: .endDay, label: "繰り返しの終了日",
            recordMissing: false).map {
                Calendar.current.startOfDay(for: $0)
            }
    }

    var normalDayShift: TaskNormalDayShift {
        normalDayShiftRaw.flatMap(TaskNormalDayShift.init(rawValue:))
            ?? .none
    }

    /// Whether a start date is set. Older data has none of
    /// this field and always had a start date.
    var hasScheduledDateValue: Bool { hasScheduledDate ?? true }

    var yearMonthValue: Int {
        min(max(yearMonth ?? 1, 1), 12)
    }

    /// Whether the named 過ごし方 is still a choice. A
    /// logically deleted (or unknown) style matches no day,
    /// and the schedule keeps naming it as it is.
    var hasActiveDayStyle: Bool {
        guard let styleID else { return false }
        return DayStyleStore.style(id: styleID)
            .map { !$0.isDeleted } ?? false
    }

    var repeatText: String {
        taskRepeatText(kind: kind, weekdays: weekdays,
                       monthDay: monthDay,
                       intervalValue: intervalValue,
                       yearMonth: yearMonth,
                       styleID: styleID,
                       normalDayShift: normalDayShift)
    }

    /// The first problem that would make the schedule mean
    /// something other than what the editor shows, in the wording
    /// both editors display.
    var validationMessage: String? {
        if kind == .weekly, weekdays.isEmpty {
            return "曜日を1つ以上選んでください。"
        }
        if kind == .monthlyWeekday, weekdays.isEmpty {
            return "曜日を選んでください。"
        }
        if kind.isDayStyleKind, styleID == nil {
            return "過ごし方を選んでください。"
        }
        if hasScheduledDateValue, let endDay,
           Calendar.current.startOfDay(for: endDay)
            < Calendar.current.startOfDay(for: startDay) {
            return "終了日は開始日以降にしてください。"
        }
        return nil
    }

    /// Keeps the parameters inside the ranges the editor offers
    /// after the kind changes, matching the task editor's
    /// long-standing behaviour.
    mutating func normalizeAfterKindChange() {
        switch kind {
        case let kind where kind.isMonthlyKind:
            intervalValue = min(max(intervalValue, 1), 24)
        case .yearly:
            intervalValue = min(max(intervalValue, 1), 10)
        case .everyWeeks:
            intervalValue = min(max(intervalValue, 1), 52)
        case .everyDays:
            intervalValue = min(max(intervalValue, 1), 365)
        default:
            break
        }
        if kind == .yearly, yearMonth == nil {
            yearMonth = Calendar.current.component(
                .month, from: startDay)
        }
        if kind == .monthlyWeekday {
            monthDay = min(max(monthDay, 1), 5)
            if weekdays.count != 1 {
                weekdays = [weekdays.sorted().first
                    ?? Calendar.current.component(
                        .weekday,
                        from: DayBoundary.current.logicalDate(for: Date()))]
            }
        }
    }
}

// MARK: - Models

struct TaskDefinition: Identifiable, Codable, Equatable {
    var id: UUID
    /// Every task tag on this task, in tag-list order
    /// wherever that order was known when they were set.
    /// Empty means タグなし.
    var tags: [String]
    /// The first tag, as older versions and the single-tag
    /// entrances (a Shortcut / link naming one tag) read
    /// and write it. Setting it replaces the combination
    /// with that one tag (or none).
    var tag: String {
        get { tags.first ?? "" }
        set { tags = TaskTags.normalized(newValue) }
    }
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
    /// Interval for `.everyDays` / `.everyWeeks`, the month
    /// interval for the monthly kinds, and the year interval
    /// for `.yearly`. 1 keeps the old every-month / every-year
    /// behaviour.
    var intervalValue: Int
    /// Month (1...12) for `.yearly`. Optional so definitions
    /// saved before yearly repeats existed decode as having
    /// none; the start day's month is used then.
    var yearMonth: Int?
    /// Normal-day shift raw value. Optional so definitions
    /// saved before this setting existed decode as
    /// 「ずらさない」 and keep their current days.
    var normalDayShiftRaw: String?
    /// The 過ごし方 id for a day-style repeat. Optional so
    /// definitions saved before custom styles existed (and
    /// old backups) decode as naming none.
    var repeatStyleID: String?
    /// First scheduled day (start of day). Also the anchor for
    /// intervals: its month / year decide which months / years
    /// an n-month / n-year repeat lands in, and its day decides
    /// the parity of an n-week repeat.
    var startDay: Date
    /// Nil (older data) or true means the date field has a
    /// date; false means it is blank. For a one-off task the
    /// task itself then has no date and stays in the normal
    /// list until done. For a repeat only the start date is
    /// blank: occurrences still land on their scheduled
    /// days, counted from `startDay` as the anchor (the
    /// creation / import day when it was left blank).
    var hasScheduledDate: Bool?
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
    /// Whether a start time is set. Optional so definitions saved
    /// before this setting existed decode as having one (their
    /// stored hour/minute keep working unchanged). New tasks made
    /// from parameters or the editor start without a start time
    /// unless one is specified; no start time means no start
    /// notification.
    var hasStartTime: Bool?
    /// Deadline kind raw value. Optional so older definitions decode
    /// as having no deadline.
    var deadlineKindRaw: String?
    /// Deadline time within the scheduled day, for `.time`.
    var deadlineHour: Int?
    var deadlineMinute: Int?
    /// When true and a deadline is set, a pending occurrence past
    /// its deadline ends as 期限切れ instead of carrying over.
    var autoExpire: Bool?
    /// File name of the attached photo in TaskPhotoStore, if any.
    /// Optional so definitions saved before photos existed (and old
    /// backups) decode as having no photo. The photo belongs to the
    /// definition, so every occurrence of a repeating task shows it.
    var photoFileName: String?
    /// Name of a Shortcuts shortcut run from this task's
    /// long-press menu. Optional so definitions saved before this
    /// existed (and old backups) decode as having none.
    var shortcutName: String?
    /// Set when the definition itself was deleted. Its existing
    /// occurrences stay, shown from the version frozen at that
    /// moment; only new generation stops.
    var deletedAt: Date? = nil

    init(id: UUID = UUID(),
         tag: String = "",
         tags: [String]? = nil,
         text: String,
         memo: String = "",
         hour: Int = 9,
         minute: Int = 0,
         repeatKind: TaskRepeatKind = .once,
         weekdays: [Int] = [],
         monthDay: Int = 1,
         intervalValue: Int = 1,
         yearMonth: Int? = nil,
         normalDayShift: TaskNormalDayShift = .none,
         repeatStyleID: String? = nil,
         startDay: Date = Date(),
         hasScheduledDate: Bool? = nil,
         endDay: Date? = nil,
         isEnabled: Bool = true,
         createdAt: Date = Date(),
         estimateMinutes: Int? = nil,
         lastActualSeconds: Int? = nil,
         skipNextIfPendingExists: Bool? = true,
         originDefinitionID: UUID? = nil,
         skippedScheduledDays: [Date]? = nil,
         photoFileName: String? = nil,
         hasStartTime: Bool? = nil,
         deadlineKind: TaskDeadlineKind = .none,
         deadlineHour: Int? = nil,
         deadlineMinute: Int? = nil,
         autoExpire: Bool? = nil,
         shortcutName: String? = nil,
         deletedAt: Date? = nil) {
        self.id = id
        self.tags = TaskTags.normalized(tags ?? [tag])
        self.text = text
        self.memo = memo
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.repeatKind = repeatKind
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        self.monthDay = min(max(monthDay, 1), 31)
        self.intervalValue = max(intervalValue, 1)
        self.yearMonth = yearMonth.map { min(max($0, 1), 12) }
        self.normalDayShiftRaw = normalDayShift == .none
            ? nil : normalDayShift.rawValue
        self.repeatStyleID = normalizedRepeatStyleID(
            repeatStyleID)
        self.startDay = Calendar.current.startOfDay(for: startDay)
        self.hasScheduledDate = hasScheduledDate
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
        self.hasStartTime = hasStartTime
        self.deadlineKindRaw = deadlineKind == .none ? nil : deadlineKind.rawValue
        self.deadlineHour = deadlineHour.map { min(max($0, 0), 23) }
        self.deadlineMinute = deadlineMinute.map { min(max($0, 0), 59) }
        self.autoExpire = autoExpire
        let trimmedShortcut = shortcutName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.shortcutName = (trimmedShortcut?.isEmpty ?? true)
            ? nil : trimmedShortcut
        self.deletedAt = deletedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, tag, tags, text, memo, hour, minute, repeatKind, weekdays
        case monthDay, intervalValue, yearMonth, normalDayShiftRaw
        case repeatStyleID
        case startDay, hasScheduledDate, endDay, isEnabled, createdAt
        case estimateMinutes, lastActualSeconds, skipNextIfPendingExists
        case originDefinitionID, skippedScheduledDays, hasStartTime
        case deadlineKindRaw, deadlineHour, deadlineMinute, autoExpire
        case photoFileName, shortcutName, deletedAt
    }

    /// Tolerant decoding: a missing or mistyped field falls back to
    /// that field's initial value only, so one broken item does not
    /// lose the whole task list. Optional fields are legitimately
    /// absent in older data, so their absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(UUID.self, forKey: .id,
                                default: UUID(), label: "タスク定義のID")
        // `tags` is the combination; older data and older
        // backups carry only the single `tag`, read as a
        // one-tag combination. A recorded empty `tags`
        // means タグなし even if a stale `tag` rides along.
        if let decoded = container.tolerantOptionalArray(
            String.self, forKey: .tags,
            label: "タスク定義のタグ", recordMissing: false) {
            tags = TaskTags.normalized(decoded)
        } else {
            tags = TaskTags.normalized(container.tolerant(
                String.self, forKey: .tag,
                default: "", label: "タスク定義のタグ"))
        }
        text = container.tolerant(String.self, forKey: .text,
                                  default: "", label: "タスク定義の名前")
        memo = container.tolerant(String.self, forKey: .memo,
                                  default: "", label: "タスク定義のメモ")
        hour = container.tolerantInt(
            forKey: .hour, default: 9, label: "タスク定義の開始時",
            range: 0...23)
        minute = container.tolerantInt(
            forKey: .minute, default: 0, label: "タスク定義の開始分",
            range: 0...59)
        repeatKind = container.tolerant(TaskRepeatKind.self, forKey: .repeatKind,
                                        default: .once, label: "タスク定義の繰り返し")
        weekdays = Array(Set(container.tolerantIntArray(
            forKey: .weekdays, label: "タスク定義の曜日",
            range: 1...7))).sorted()
        monthDay = container.tolerantInt(
            forKey: .monthDay, default: 1,
            label: "タスク定義の毎月の日", range: 1...31)
        intervalValue = container.tolerantInt(
            forKey: .intervalValue, default: 1,
            label: "タスク定義の間隔", range: 1...Int.max)
        yearMonth = container.tolerantOptionalInt(
            forKey: .yearMonth, label: "タスク定義の毎年の月",
            range: 1...12)
        normalDayShiftRaw = container.tolerantOptional(
            String.self, forKey: .normalDayShiftRaw,
            label: "タスク定義の通常の日へのずらし", recordMissing: false)
        repeatStyleID = normalizedRepeatStyleID(
            container.tolerantOptional(
                String.self, forKey: .repeatStyleID,
                label: "タスク定義の繰り返しの過ごし方",
                recordMissing: false))
        startDay = Calendar.current.startOfDay(for: container.tolerant(
            Date.self, forKey: .startDay, default: Date(), label: "タスク定義の開始日"))
        hasScheduledDate = container.tolerantOptional(
            Bool.self, forKey: .hasScheduledDate,
            label: "タスク定義の日付の有無", recordMissing: false)
        endDay = container.tolerantOptional(Date.self, forKey: .endDay,
                                            label: "タスク定義の終了日",
                                            recordMissing: false)
            .map { Calendar.current.startOfDay(for: $0) }
        isEnabled = container.tolerant(Bool.self, forKey: .isEnabled,
                                       default: true, label: "タスク定義の有効状態")
        createdAt = container.tolerant(Date.self, forKey: .createdAt,
                                       default: Date(), label: "タスク定義の作成日時")
        estimateMinutes = container.tolerantOptionalInt(
            forKey: .estimateMinutes, label: "タスク定義の目安時間",
            range: 0...1440)
        lastActualSeconds = container.tolerantOptional(
            Int.self, forKey: .lastActualSeconds, label: "タスク定義の前回の実際時間",
            recordMissing: false)
        skipNextIfPendingExists = container.tolerantOptional(
            Bool.self, forKey: .skipNextIfPendingExists,
            label: "タスク定義の未完了時の次回スキップ", recordMissing: false)
        originDefinitionID = container.tolerantOptional(
            UUID.self, forKey: .originDefinitionID, label: "タスク定義の元のタスクID",
            recordMissing: false)
        skippedScheduledDays = container.tolerantOptionalArray(
            Date.self, forKey: .skippedScheduledDays,
            label: "タスク定義のスキップした予定日", recordMissing: false)?
            .map { Calendar.current.startOfDay(for: $0) }
        hasStartTime = container.tolerantOptional(
            Bool.self, forKey: .hasStartTime, label: "タスク定義の開始時間の有無",
            recordMissing: false)
        deadlineKindRaw = container.tolerantOptional(
            String.self, forKey: .deadlineKindRaw, label: "タスク定義の期限の種類",
            recordMissing: false)
        deadlineHour = container.tolerantOptionalInt(
            forKey: .deadlineHour, label: "タスク定義の期限の時",
            range: 0...23)
        deadlineMinute = container.tolerantOptionalInt(
            forKey: .deadlineMinute, label: "タスク定義の期限の分",
            range: 0...59)
        autoExpire = container.tolerantOptional(
            Bool.self, forKey: .autoExpire, label: "タスク定義の期限切れ自動終了",
            recordMissing: false)
        photoFileName = container.tolerantOptional(
            String.self, forKey: .photoFileName, label: "タスク定義の写真",
            recordMissing: false)
        let trimmedShortcut = container.tolerantOptional(
            String.self, forKey: .shortcutName, label: "タスク定義のショートカット名",
            recordMissing: false)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        shortcutName = (trimmedShortcut?.isEmpty ?? true) ? nil : trimmedShortcut
        deletedAt = container.tolerantOptional(
            Date.self, forKey: .deletedAt,
            label: "タスク定義の削除日時", recordMissing: false)
    }

    /// Writes the combination as `tags` and its first
    /// entry as the single `tag`, so a backup or payload
    /// written here still reads in an older version as
    /// that one tag (the topmost, where the order was
    /// kept) instead of failing to read.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(tag, forKey: .tag)
        try container.encode(tags, forKey: .tags)
        try container.encode(text, forKey: .text)
        try container.encode(memo, forKey: .memo)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        try container.encode(repeatKind, forKey: .repeatKind)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(monthDay, forKey: .monthDay)
        try container.encode(intervalValue, forKey: .intervalValue)
        try container.encodeIfPresent(yearMonth, forKey: .yearMonth)
        try container.encodeIfPresent(
            normalDayShiftRaw, forKey: .normalDayShiftRaw)
        try container.encodeIfPresent(
            repeatStyleID, forKey: .repeatStyleID)
        try container.encode(startDay, forKey: .startDay)
        try container.encodeIfPresent(
            hasScheduledDate, forKey: .hasScheduledDate)
        try container.encodeIfPresent(endDay, forKey: .endDay)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(
            estimateMinutes, forKey: .estimateMinutes)
        try container.encodeIfPresent(
            lastActualSeconds, forKey: .lastActualSeconds)
        try container.encodeIfPresent(
            skipNextIfPendingExists,
            forKey: .skipNextIfPendingExists)
        try container.encodeIfPresent(
            originDefinitionID, forKey: .originDefinitionID)
        try container.encodeIfPresent(
            skippedScheduledDays, forKey: .skippedScheduledDays)
        try container.encodeIfPresent(
            hasStartTime, forKey: .hasStartTime)
        try container.encodeIfPresent(
            deadlineKindRaw, forKey: .deadlineKindRaw)
        try container.encodeIfPresent(
            deadlineHour, forKey: .deadlineHour)
        try container.encodeIfPresent(
            deadlineMinute, forKey: .deadlineMinute)
        try container.encodeIfPresent(autoExpire, forKey: .autoExpire)
        try container.encodeIfPresent(
            photoFileName, forKey: .photoFileName)
        try container.encodeIfPresent(
            shortcutName, forKey: .shortcutName)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }

    /// Existing definitions without the stored setting default to on.
    var skipsNextIfPendingExists: Bool { skipNextIfPendingExists ?? true }

    /// The repeat definition this task belongs to: itself, or the origin
    /// for a remaining task created by pausing.
    var repeatOriginID: UUID { originDefinitionID ?? id }

    var timeText: String { String(format: "%d:%02d", hour, minute) }

    /// Whether the date field has a date. Older definitions
    /// always had one.
    var hasScheduledDateValue: Bool { hasScheduledDate ?? true }

    /// A one-off task with a blank date: no scheduled day,
    /// no start time, no deadline, never overdue. A repeat
    /// with a blank start date is not this; its occurrences
    /// have their own days.
    var isDatelessOneOff: Bool {
        repeatKind == .once && !hasScheduledDateValue
    }

    /// Definitions saved before start times became optional keep
    /// their stored time.
    var hasStartTimeValue: Bool { hasStartTime ?? true }

    var deadlineKind: TaskDeadlineKind {
        deadlineKindRaw.flatMap(TaskDeadlineKind.init(rawValue:)) ?? .none
    }

    var autoExpires: Bool { autoExpire ?? false }

    /// The repeat settings as the value shared with reminders.
    /// The stored fields above stay as they are, so existing
    /// task data and backups keep their format.
    var repeatSchedule: RepeatSchedule {
        get {
            RepeatSchedule(
                kind: repeatKind, weekdays: weekdays,
                monthDay: monthDay, intervalValue: intervalValue,
                yearMonth: yearMonth
                    ?? Calendar.current.component(.month, from: startDay),
                styleID: repeatStyleID,
                normalDayShift: normalDayShiftRaw
                    .flatMap(TaskNormalDayShift.init(rawValue:)) ?? .none,
                startDay: startDay,
                hasScheduledDate: hasScheduledDate,
                endDay: endDay)
        }
        set {
            repeatKind = newValue.kind
            weekdays = newValue.weekdays
            monthDay = newValue.monthDay
            intervalValue = newValue.intervalValue
            yearMonth = newValue.yearMonth
            normalDayShiftRaw = newValue.normalDayShiftRaw
            repeatStyleID = newValue.styleID
            startDay = newValue.startDay
            hasScheduledDate = newValue.hasScheduledDate
            endDay = newValue.endDay
        }
    }

    /// Definitions saved before the shift setting existed do
    /// not shift.
    var normalDayShift: TaskNormalDayShift {
        repeatSchedule.normalDayShift
    }

    /// Month for `.yearly`, falling back to the start day's
    /// month for definitions without a stored month.
    var yearMonthValue: Int {
        repeatSchedule.yearMonthValue
    }

    var deadlineTimeText: String {
        String(format: "%d:%02d", deadlineHour ?? 23, deadlineMinute ?? 59)
    }

    /// Short deadline label, e.g. "期限 その日の終わり". Nil when
    /// no deadline is set.
    var deadlineText: String? {
        if isDatelessOneOff { return nil }
        switch deadlineKind {
        case .none: return nil
        case .endOfDay: return "期限 その日の終わり"
        case .time: return "期限 \(deadlineTimeText)"
        }
    }

    /// The real moment the deadline for an occurrence on
    /// `effectiveDay` passes. Nil when no deadline is set.
    func deadlineDate(effectiveDay: Date, boundary: DayBoundary) -> Date? {
        if isDatelessOneOff { return nil }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: effectiveDay)
        switch deadlineKind {
        case .none:
            return nil
        case .endOfDay:
            // The end of the logical day is the start of the next one.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else {
                return nil
            }
            return boundary.actualStart(ofLogicalDay: next)
        case .time:
            return boundary.notificationStart(
                scheduledDay: day,
                hour: deadlineHour ?? 23,
                minute: deadlineMinute ?? 59
            )
        }
    }

    /// The real moment the scheduled start time for an occurrence
    /// on `effectiveDay` arrives. Nil when no start time is set.
    func scheduledStartDate(effectiveDay: Date,
                            boundary: DayBoundary) -> Date? {
        guard hasStartTimeValue, !isDatelessOneOff else { return nil }
        return boundary.notificationStart(
            scheduledDay: effectiveDay, hour: hour, minute: minute)
    }

    var repeatText: String { repeatSchedule.repeatText }

    /// Whether occurrences are generated / shown / notified.
    /// `isEnabled` is the repeat switch: a one-off task keeps it
    /// off, but still occurs once.
    var generatesOccurrences: Bool {
        repeatKind == .once || isEnabled
    }

    var summaryText: String {
        var parts = [repeatText]
        if hasStartTimeValue, !isDatelessOneOff { parts.append(timeText) }
        if let deadlineText { parts.append(deadlineText) }
        if let estimateMinutes { parts.append("目安\(estimateMinutes)分") }
        var text = parts.joined(separator: "・")
        if repeatKind != .once, !isEnabled { text += "（停止中）" }
        return text
    }

}

enum TaskOccurrenceStatus: String, Codable, Equatable {
    case pending
    case completed
    case skipped
    case deleted
    /// Ended automatically past its deadline. Kept apart from
    /// 「また今度」 in records; no points are awarded.
    case expired
}

extension TaskOccurrence {
    /// The one running state every start entrance
    /// lands in (start tap, notification, entering an
    /// actual start in the editor): running from
    /// `date`, and no longer また今度 for a
    /// occurrence taken out for today. Whether a start may
    /// happen (pending only) stays with each entrance.
    mutating func applyStart(at date: Date) {
        skippedAt = nil
        startedAt = dateWithSecondsZeroed(date)
    }

    /// Whether a start, completion or skip later than
    /// `date` is already recorded on this occurrence. A
    /// queued operation from a previous day (Watch,
    /// widget, notification) is settled on its operation
    /// day only and must not overwrite the state such a
    /// later operation left behind today. The actual
    /// start of a finished run and an expiry count too:
    /// both are traces of the occurrence having moved on
    /// after `date`, even when it was later reopened.
    func hasOperationAfter(_ date: Date) -> Bool {
        [startedAt, actualStartedAt, completedAt, skippedAt,
         expiredAt]
            .compactMap(optionalDateWithSecondsZeroed)
            .contains { $0 > date }
    }

    /// Whether a start, completion or skip later than
    /// `date` but on the same logical day is recorded.
    /// Such an operation is the final word for that day,
    /// so an older queued operation for the same day is
    /// not settled into that day's done history either;
    /// a later operation on a following day leaves the
    /// operation day's settlement standing.
    func hasOperationAfter(_ date: Date,
                           onSameLogicalDay boundary: DayBoundary)
        -> Bool {
        [startedAt, completedAt, skippedAt]
            .compactMap(optionalDateWithSecondsZeroed)
            .contains {
                $0 > date
                    && boundary.isSameLogicalDay($0, date)
            }
    }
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
    /// Actual duration in seconds for this occurrence.
    /// Finishing without a start tap registers zero,
    /// matching its start and end both being the
    /// finishing moment; the definition's previous
    /// measured duration is left untouched then.
    var actualSeconds: Int?
    /// Actual start recorded at completion, kept after
    /// finishing so the list can show when it really ran.
    /// Finishing without a start tap records the finishing
    /// moment here as both start and end. Nil in older
    /// data and while unfinished; separate from
    /// `startedAt`, which only means running now.
    var actualStartedAt: Date? = nil
    /// When it expired past its deadline, if it did.
    var expiredAt: Date?
    /// Day this occurrence was moved to by 「明日にする」. The
    /// scheduled day stays as the occurrence's identity so repeat
    /// generation never recreates the original day; the effective
    /// day (and with it the deadline) is this day when set.
    var postponedToDay: Date?
    /// Per-occurrence overrides set by 「今回分を編集」. All optional
    /// so occurrences saved before overrides existed (and old
    /// backups) decode as following the definition. A nil override
    /// means "use the definition value" for that item.
    var overrideText: String?
    /// This occurrence's own tag combination, when it
    /// differs from the definition's. Nil follows the
    /// definition; an empty array is a real override
    /// (タグなし this time).
    var overrideTags: [String]?
    /// The first overridden tag, as older versions read
    /// it: nil follows the definition, "" is タグなし.
    var overrideTag: String? {
        get {
            guard let overrideTags else { return nil }
            return overrideTags.first ?? ""
        }
        set {
            overrideTags = newValue.map {
                TaskTags.normalized($0)
            }
        }
    }
    var overrideHasStartTime: Bool?
    var overrideHour: Int?
    var overrideMinute: Int?
    /// True when the estimate itself is overridden;
    /// `overrideEstimateMinutes` nil then means no estimate.
    var overrideEstimateSet: Bool?
    var overrideEstimateMinutes: Int?
    /// True when the deadline itself is overridden; a `.none`
    /// `overrideDeadlineKindRaw` then means no deadline.
    var overrideDeadlineSet: Bool?
    var overrideDeadlineKindRaw: String?
    var overrideDeadlineHour: Int?
    var overrideDeadlineMinute: Int?
    var overrideAutoExpire: Bool?
    /// True for an occurrence the user created by hand from a
    /// repeat (「タスクを作成」), as opposed to one the repeat
    /// schedule generated. A manual occurrence is otherwise
    /// exactly like a generated one, but it does not count
    /// as the scheduled occurrence for its day: automatic
    /// generation still creates the scheduled one when
    /// 「未完了が残っていたら次回分を作らない」 is off, and
    /// generation never removes a manual occurrence for
    /// falling outside the repeat schedule. Optional so
    /// occurrences saved before this existed decode as
    /// generated ones.
    var isManuallyCreated: Bool?
    /// The actual calendar date the user entered for this
    /// occurrence (manual creation, 「今回分を編集」, or a
    /// one-off task), kept as entered. The day boundary only
    /// decides which logical day that actual date plus start
    /// time belongs to; changing the boundary reclassifies
    /// the occurrence without moving the entered date.
    /// Nil for schedule-generated occurrences, whose actual
    /// date follows the repeat schedule and the boundary.
    var actualCalendarDay: Date?
    /// The logical day this occurrence was finished on
    /// (completed, skipped or expired), fixed at that moment
    /// under the day boundary then in effect. Changing the
    /// boundary later reclassifies unfinished tasks only;
    /// a finished task's record day never moves.
    var finishedLogicalDay: Date?
    /// Overridden memo for this occurrence only. An empty string is
    /// a real override (no memo), unlike a nil override.
    var overrideMemo: String?
    /// Overridden shortcut name / URL for this occurrence
    /// only. An empty string is a real override (no
    /// shortcut this time), unlike a nil override, which
    /// follows the definition.
    var overrideShortcutName: String?
    /// Immutable definition version used once this occurrence
    /// has finished, or after its definition was deleted.
    var frozenVersionID: UUID? = nil
    /// True when the photo itself is overridden;
    /// `overridePhotoFileName` nil then means no photo for
    /// this occurrence. Set when a finished occurrence is
    /// revived and its frozen photo differs from the latest
    /// definition's, so reviving never changes the picture.
    var overridePhotoSet: Bool?
    var overridePhotoFileName: String?
    /// True once this occurrence has finished and been
    /// revived. Generation must not remove it for falling
    /// outside an edited schedule, nor move a one-off's day
    /// to the definition date: the user brought this exact
    /// occurrence back.
    var hasFinishedBefore: Bool?
    /// True when this occurrence was completed by pausing:
    /// the remaining task carries the work, so this
    /// completion earns no point and no stamp. Optional so
    /// older data decodes as a normal completion.
    var pausedCompletion: Bool? = nil
    /// This occurrence's own date presence, when it differs
    /// from what the definition implies: false is a dateless
    /// occurrence (its date was cleared; it stays in the
    /// normal list, また今度 only removes it for that
    /// day, and 明日にする is not offered), true is a dated
    /// occurrence of a dateless one-off definition. Nil
    /// follows the definition: a dateless one-off is
    /// dateless, every other occurrence has its day.
    /// `scheduledDay` stays as the occurrence's identity /
    /// anchor either way, so generation never recreates it.
    var overrideHasScheduledDate: Bool? = nil

    init(id: UUID = UUID(),
         definitionID: UUID,
         scheduledDay: Date,
         status: TaskOccurrenceStatus = .pending,
         extraMemo: String = "",
         completedAt: Date? = nil,
         skippedAt: Date? = nil,
         startedAt: Date? = nil,
         actualSeconds: Int? = nil,
         actualStartedAt: Date? = nil,
         expiredAt: Date? = nil,
         postponedToDay: Date? = nil,
         overrideText: String? = nil,
         overrideTag: String? = nil,
         overrideTags: [String]? = nil,
         overrideHasStartTime: Bool? = nil,
         overrideHour: Int? = nil,
         overrideMinute: Int? = nil,
         overrideEstimateSet: Bool? = nil,
         overrideEstimateMinutes: Int? = nil,
         overrideDeadlineSet: Bool? = nil,
         overrideDeadlineKindRaw: String? = nil,
         overrideDeadlineHour: Int? = nil,
         overrideDeadlineMinute: Int? = nil,
         overrideAutoExpire: Bool? = nil,
         isManuallyCreated: Bool? = nil,
         actualCalendarDay: Date? = nil,
         finishedLogicalDay: Date? = nil,
         overrideMemo: String? = nil,
         overrideShortcutName: String? = nil,
         frozenVersionID: UUID? = nil,
         overridePhotoSet: Bool? = nil,
         overridePhotoFileName: String? = nil,
         hasFinishedBefore: Bool? = nil,
         pausedCompletion: Bool? = nil,
         overrideHasScheduledDate: Bool? = nil) {
        self.id = id
        self.definitionID = definitionID
        self.scheduledDay = Calendar.current.startOfDay(for: scheduledDay)
        self.status = status
        self.extraMemo = extraMemo
        self.completedAt = completedAt
        self.skippedAt = skippedAt
        self.startedAt = startedAt
        self.actualSeconds = actualSeconds
        self.actualStartedAt = actualStartedAt
        self.expiredAt = expiredAt
        self.postponedToDay = postponedToDay.map {
            Calendar.current.startOfDay(for: $0)
        }
        self.overrideText = overrideText
        self.overrideTags = overrideTags.map {
            TaskTags.normalized($0)
        } ?? overrideTag.map { TaskTags.normalized($0) }
        self.overrideHasStartTime = overrideHasStartTime
        self.overrideHour = overrideHour.map { min(max($0, 0), 23) }
        self.overrideMinute = overrideMinute.map { min(max($0, 0), 59) }
        self.overrideEstimateSet = overrideEstimateSet
        self.overrideEstimateMinutes = overrideEstimateMinutes.map {
            min(max($0, 0), 1440)
        }
        self.overrideDeadlineSet = overrideDeadlineSet
        self.overrideDeadlineKindRaw = overrideDeadlineKindRaw
        self.overrideDeadlineHour = overrideDeadlineHour.map {
            min(max($0, 0), 23)
        }
        self.overrideDeadlineMinute = overrideDeadlineMinute.map {
            min(max($0, 0), 59)
        }
        self.overrideAutoExpire = overrideAutoExpire
        self.isManuallyCreated = isManuallyCreated
        self.actualCalendarDay = actualCalendarDay
        self.finishedLogicalDay = finishedLogicalDay
        self.overrideMemo = overrideMemo
        self.overrideShortcutName = overrideShortcutName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.frozenVersionID = frozenVersionID
        self.overridePhotoSet = overridePhotoSet
        self.overridePhotoFileName = overridePhotoFileName
        self.hasFinishedBefore = hasFinishedBefore
        self.pausedCompletion = pausedCompletion
        self.overrideHasScheduledDate = overrideHasScheduledDate
    }

    /// Whether any per-occurrence override is stored.
    var hasOverrides: Bool {
        overrideText != nil || overrideTags != nil
            || overrideHasStartTime != nil || overrideHour != nil
            || overrideMinute != nil || overrideEstimateSet != nil
            || overrideEstimateMinutes != nil || overrideDeadlineSet != nil
            || overrideDeadlineKindRaw != nil || overrideDeadlineHour != nil
            || overrideDeadlineMinute != nil || overrideAutoExpire != nil
            || overrideMemo != nil || overrideShortcutName != nil
            || overridePhotoSet != nil
            || overrideHasScheduledDate != nil
    }

    /// Drops every per-occurrence override, back to the definition.
    mutating func clearOverrides() {
        overrideText = nil
        overrideTags = nil
        overrideHasStartTime = nil
        overrideHour = nil
        overrideMinute = nil
        overrideEstimateSet = nil
        overrideEstimateMinutes = nil
        overrideDeadlineSet = nil
        overrideDeadlineKindRaw = nil
        overrideDeadlineHour = nil
        overrideDeadlineMinute = nil
        overrideAutoExpire = nil
        overrideMemo = nil
        overrideShortcutName = nil
        overridePhotoSet = nil
        overridePhotoFileName = nil
        overrideHasScheduledDate = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, definitionID, scheduledDay, status, extraMemo
        case completedAt, skippedAt, startedAt, actualSeconds
        case actualStartedAt
        case expiredAt, postponedToDay
        case overrideText, overrideTag, overrideTags, overrideHasStartTime
        case overrideHour, overrideMinute, overrideEstimateSet
        case overrideEstimateMinutes, overrideDeadlineSet
        case overrideDeadlineKindRaw, overrideDeadlineHour
        case overrideDeadlineMinute, overrideAutoExpire, isManuallyCreated
        case actualCalendarDay, finishedLogicalDay, overrideMemo
        case overrideShortcutName, frozenVersionID
        case overridePhotoSet, overridePhotoFileName
        case hasFinishedBefore, pausedCompletion
        case overrideHasScheduledDate
    }

    /// Tolerant decoding, like the definition: a missing or
    /// mistyped field falls back to that field's initial value
    /// only. Overrides and other optional fields are legitimately
    /// absent in older data, so their absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(UUID.self, forKey: .id,
                                default: UUID(), label: "タスク回のID")
        definitionID = container.tolerant(UUID.self, forKey: .definitionID,
                                          default: UUID(), label: "タスク回のタスクID")
        scheduledDay = Calendar.current.startOfDay(for: container.tolerant(
            Date.self, forKey: .scheduledDay, default: Date(),
            label: "タスク回の予定日"))
        status = container.tolerant(TaskOccurrenceStatus.self, forKey: .status,
                                    default: .pending, label: "タスク回の状態")
        extraMemo = container.tolerant(String.self, forKey: .extraMemo,
                                       default: "", label: "タスク回の追記メモ")
        completedAt = container.tolerantOptional(
            Date.self, forKey: .completedAt, label: "タスク回の完了日時",
            recordMissing: false)
        skippedAt = container.tolerantOptional(
            Date.self, forKey: .skippedAt, label: SkipActionWording.taskOccurrenceSkippedAtLabel,
            recordMissing: false)
        startedAt = container.tolerantOptional(
            Date.self, forKey: .startedAt, label: "タスク回の開始日時",
            recordMissing: false)
        actualSeconds = container.tolerantOptional(
            Int.self, forKey: .actualSeconds, label: "タスク回の実際時間",
            recordMissing: false)
        actualStartedAt = container.tolerantOptional(
            Date.self, forKey: .actualStartedAt,
            label: "タスク回の実際の開始日時", recordMissing: false)
        expiredAt = container.tolerantOptional(
            Date.self, forKey: .expiredAt, label: "タスク回の期限切れ日時",
            recordMissing: false)
        postponedToDay = container.tolerantOptional(
            Date.self, forKey: .postponedToDay, label: "タスク回の延期先の日",
            recordMissing: false)
            .map { Calendar.current.startOfDay(for: $0) }
        overrideText = container.tolerantOptional(
            String.self, forKey: .overrideText, label: "タスク回の今回分の名前",
            recordMissing: false)
        if let decoded = container.tolerantOptionalArray(
            String.self, forKey: .overrideTags,
            label: "タスク回の今回分のタグ", recordMissing: false) {
            overrideTags = TaskTags.normalized(decoded)
        } else {
            overrideTags = container.tolerantOptional(
                String.self, forKey: .overrideTag,
                label: "タスク回の今回分のタグ",
                recordMissing: false).map {
                    TaskTags.normalized($0)
                }
        }
        overrideHasStartTime = container.tolerantOptional(
            Bool.self, forKey: .overrideHasStartTime,
            label: "タスク回の今回分の開始時間の有無", recordMissing: false)
        overrideHour = container.tolerantOptionalInt(
            forKey: .overrideHour, label: "タスク回の今回分の開始時",
            range: 0...23)
        overrideMinute = container.tolerantOptionalInt(
            forKey: .overrideMinute, label: "タスク回の今回分の開始分",
            range: 0...59)
        overrideEstimateSet = container.tolerantOptional(
            Bool.self, forKey: .overrideEstimateSet,
            label: "タスク回の今回分の目安時間の上書き", recordMissing: false)
        overrideEstimateMinutes = container.tolerantOptionalInt(
            forKey: .overrideEstimateMinutes,
            label: "タスク回の今回分の目安時間", range: 0...1440)
        overrideDeadlineSet = container.tolerantOptional(
            Bool.self, forKey: .overrideDeadlineSet,
            label: "タスク回の今回分の期限の上書き", recordMissing: false)
        overrideDeadlineKindRaw = container.tolerantOptional(
            String.self, forKey: .overrideDeadlineKindRaw,
            label: "タスク回の今回分の期限の種類", recordMissing: false)
        overrideDeadlineHour = container.tolerantOptionalInt(
            forKey: .overrideDeadlineHour,
            label: "タスク回の今回分の期限の時", range: 0...23)
        overrideDeadlineMinute = container.tolerantOptionalInt(
            forKey: .overrideDeadlineMinute,
            label: "タスク回の今回分の期限の分", range: 0...59)
        overrideAutoExpire = container.tolerantOptional(
            Bool.self, forKey: .overrideAutoExpire,
            label: "タスク回の今回分の期限切れ自動終了", recordMissing: false)
        isManuallyCreated = container.tolerantOptional(
            Bool.self, forKey: .isManuallyCreated,
            label: "タスク回の手動作成", recordMissing: false)
        actualCalendarDay = container.tolerantOptional(
            Date.self, forKey: .actualCalendarDay,
            label: "タスク回の実際の日付", recordMissing: false)
        finishedLogicalDay = container.tolerantOptional(
            Date.self, forKey: .finishedLogicalDay,
            label: "タスク回の終わった日", recordMissing: false)
        overrideMemo = container.tolerantOptional(
            String.self, forKey: .overrideMemo, label: "タスク回の今回分のメモ",
            recordMissing: false)
        overrideShortcutName = container.tolerantOptional(
            String.self, forKey: .overrideShortcutName,
            label: "タスク回の今回分のショートカット名",
            recordMissing: false)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        frozenVersionID = container.tolerantOptional(
            UUID.self, forKey: .frozenVersionID,
            label: "タスク回の表示用コピー", recordMissing: false)
        overridePhotoSet = container.tolerantOptional(
            Bool.self, forKey: .overridePhotoSet,
            label: "タスク回の今回分の写真の上書き",
            recordMissing: false)
        overridePhotoFileName = container.tolerantOptional(
            String.self, forKey: .overridePhotoFileName,
            label: "タスク回の今回分の写真", recordMissing: false)
        hasFinishedBefore = container.tolerantOptional(
            Bool.self, forKey: .hasFinishedBefore,
            label: "タスク回の復活済み", recordMissing: false)
        pausedCompletion = container.tolerantOptional(
            Bool.self, forKey: .pausedCompletion,
            label: "タスク回の一時停止完了", recordMissing: false)
        overrideHasScheduledDate = container.tolerantOptional(
            Bool.self, forKey: .overrideHasScheduledDate,
            label: "タスク回の日付の有無", recordMissing: false)
    }

    /// Writes the overridden combination as
    /// `overrideTags` and its first entry as the single
    /// `overrideTag` older versions read ("" for a
    /// タグなし override, absent when following the
    /// definition).
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(definitionID, forKey: .definitionID)
        try container.encode(scheduledDay, forKey: .scheduledDay)
        try container.encode(status, forKey: .status)
        try container.encode(extraMemo, forKey: .extraMemo)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encodeIfPresent(skippedAt, forKey: .skippedAt)
        try container.encodeIfPresent(startedAt, forKey: .startedAt)
        try container.encodeIfPresent(
            actualSeconds, forKey: .actualSeconds)
        try container.encodeIfPresent(
            actualStartedAt, forKey: .actualStartedAt)
        try container.encodeIfPresent(expiredAt, forKey: .expiredAt)
        try container.encodeIfPresent(
            postponedToDay, forKey: .postponedToDay)
        try container.encodeIfPresent(
            overrideText, forKey: .overrideText)
        try container.encodeIfPresent(overrideTag, forKey: .overrideTag)
        try container.encodeIfPresent(
            overrideTags, forKey: .overrideTags)
        try container.encodeIfPresent(
            overrideHasStartTime, forKey: .overrideHasStartTime)
        try container.encodeIfPresent(overrideHour, forKey: .overrideHour)
        try container.encodeIfPresent(
            overrideMinute, forKey: .overrideMinute)
        try container.encodeIfPresent(
            overrideEstimateSet, forKey: .overrideEstimateSet)
        try container.encodeIfPresent(
            overrideEstimateMinutes, forKey: .overrideEstimateMinutes)
        try container.encodeIfPresent(
            overrideDeadlineSet, forKey: .overrideDeadlineSet)
        try container.encodeIfPresent(
            overrideDeadlineKindRaw, forKey: .overrideDeadlineKindRaw)
        try container.encodeIfPresent(
            overrideDeadlineHour, forKey: .overrideDeadlineHour)
        try container.encodeIfPresent(
            overrideDeadlineMinute, forKey: .overrideDeadlineMinute)
        try container.encodeIfPresent(
            overrideAutoExpire, forKey: .overrideAutoExpire)
        try container.encodeIfPresent(
            isManuallyCreated, forKey: .isManuallyCreated)
        try container.encodeIfPresent(
            actualCalendarDay, forKey: .actualCalendarDay)
        try container.encodeIfPresent(
            finishedLogicalDay, forKey: .finishedLogicalDay)
        try container.encodeIfPresent(
            overrideMemo, forKey: .overrideMemo)
        try container.encodeIfPresent(
            overrideShortcutName, forKey: .overrideShortcutName)
        try container.encodeIfPresent(
            frozenVersionID, forKey: .frozenVersionID)
        try container.encodeIfPresent(
            overridePhotoSet, forKey: .overridePhotoSet)
        try container.encodeIfPresent(
            overridePhotoFileName, forKey: .overridePhotoFileName)
        try container.encodeIfPresent(
            hasFinishedBefore, forKey: .hasFinishedBefore)
        try container.encodeIfPresent(
            pausedCompletion, forKey: .pausedCompletion)
        try container.encodeIfPresent(
            overrideHasScheduledDate, forKey: .overrideHasScheduledDate)
    }

    /// Whether this occurrence has a date, judged with the
    /// definition it is shown with. See
    /// `overrideHasScheduledDate`.
    func hasScheduledDate(definition: TaskDefinition) -> Bool {
        overrideHasScheduledDate ?? !definition.isDatelessOneOff
    }

    /// Whether 「また今度」 only takes this
    /// occurrence out of today's targets, leaving it
    /// pending to return tomorrow, instead of ending
    /// it as `.skipped`. A dateless occurrence and a
    /// one-off (繰り返しではない) task stay pending;
    /// a repeat occurrence ends, including one created
    /// by hand from its repeat. A remaining task made
    /// by pausing is a one-off definition (its origin
    /// link alone does not make it a repeat), so it
    /// stays pending. Judged by the definition this
    /// occurrence is shown with, so a frozen version
    /// decides for an occurrence left behind by a
    /// deleted definition. This is the one place
    /// every skip entrance and the display judgement
    /// read, so they cannot drift apart.
    func staysPendingWhenSkipped(
        definition: TaskDefinition
    ) -> Bool {
        !hasScheduledDate(definition: definition)
            || definition.repeatKind == .once
    }

    /// Whether this occurrence counts in `day`'s day
    /// record / all-done bonus judgement, judged by
    /// the definition it is shown with. A dateless
    /// task belongs to the day it was finished or
    /// taken out for; its anchor day says nothing. A
    /// dated task belongs to its effective day, and
    /// an overdue one also to a later day it was
    /// taken out for with 「また今度」 (that
    /// day's record counted it, so the next day's
    /// recomputation must not drop it). A future
    /// task taken out early belongs to neither: it
    /// was not in that day's targets.
    func belongsToDayRecord(
        day: Date, definition: TaskDefinition,
        boundary: DayBoundary
    ) -> Bool {
        func wasOn(_ date: Date?) -> Bool {
            guard let date else { return false }
            return boundary.logicalDate(for: date) == day
        }
        guard hasScheduledDate(definition: definition)
        else {
            return wasOn(completedAt) || wasOn(skippedAt)
        }
        return effectiveDay == day
            || (effectiveDay < day && wasOn(skippedAt))
    }

    /// When it was completed, skipped or expired, if it was.
    var operatedAt: Date? { completedAt ?? skippedAt ?? expiredAt }

    /// Logical day this occurrence finished on, for the past
    /// list. Expired tasks belong to their scheduled day
    /// (the same reading as the normal list), even when the
    /// expiry moment itself falls at the next day's start.
    var finishedDay: Date? {
        guard status == .completed || status == .skipped
                || status == .expired else { return nil }
        if status == .expired { return effectiveDay }
        return finishedLogicalDay
            ?? operatedAt.map {
                DayBoundary.operationLogicalDay(at: $0)
            }
    }

    /// Whether the user created this occurrence by hand from
    /// its repeat, rather than the schedule generating it.
    var manuallyCreated: Bool { isManuallyCreated ?? false }

    /// The logical day this occurrence currently belongs to.
    var effectiveDay: Date {
        Calendar.current.startOfDay(for: postponedToDay ?? scheduledDay)
    }
}

/// The values one occurrence actually shows and follows: the
/// definition values with that occurrence's overrides applied.
/// Shared by the list, the editor, expiry, notifications and the
/// widget so every surface judges the same way. With no
/// occurrence, it is just the definition values.
struct EffectiveTaskValues: Equatable {
    /// Whether this occurrence has a date. Without one the
    /// stored start time / deadline below stay as entered
    /// (`storedHasStartTime` and friends) but are inactive:
    /// `hasStartTime` is false, `deadlineKind` is `.none`
    /// and `autoExpires` is false, so notifications, expiry
    /// and overdue judgement never use them. Entering a
    /// date again reactivates the stored values.
    var hasScheduledDate: Bool
    var storedHasStartTime: Bool
    var storedDeadlineKind: TaskDeadlineKind
    var storedDeadlineHour: Int?
    var storedDeadlineMinute: Int?
    var storedAutoExpires: Bool
    var text: String
    /// Every task tag this occurrence carries; empty is
    /// タグなし. The one combination list, counts,
    /// notifications, badge and every other surface judge.
    var tags: [String]
    /// The first tag, for the places that show or hand
    /// over a single name.
    var tag: String { tags.first ?? "" }
    var memo: String
    var hasStartTime: Bool
    var hour: Int
    var minute: Int
    var estimateMinutes: Int?
    var deadlineKind: TaskDeadlineKind
    var deadlineHour: Int?
    var deadlineMinute: Int?
    var autoExpires: Bool
    /// Shortcut name / URL this occurrence runs, if any.
    var shortcutName: String?
    /// Photo file this occurrence shows, if any.
    var photoFileName: String?

    init(definition: TaskDefinition, occurrence: TaskOccurrence? = nil) {
        hasScheduledDate = occurrence?.hasScheduledDate(
            definition: definition) ?? !definition.isDatelessOneOff
        text = occurrence?.overrideText ?? definition.text
        tags = occurrence?.overrideTags ?? definition.tags
        if let overrideMemo = occurrence?.overrideMemo {
            // An empty override memo is a real value (no memo).
            memo = overrideMemo
        } else {
            memo = [definition.memo, occurrence?.extraMemo ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }
        if let overrideHasStartTime = occurrence?.overrideHasStartTime {
            storedHasStartTime = overrideHasStartTime
            hour = occurrence?.overrideHour ?? definition.hour
            minute = occurrence?.overrideMinute ?? definition.minute
        } else {
            storedHasStartTime = definition.hasStartTimeValue
            hour = definition.hour
            minute = definition.minute
        }
        hasStartTime = storedHasStartTime && hasScheduledDate
        if occurrence?.overrideEstimateSet == true {
            // Nil here means no estimate for this occurrence.
            estimateMinutes = occurrence?.overrideEstimateMinutes
        } else {
            estimateMinutes = definition.estimateMinutes
        }
        if occurrence?.overrideDeadlineSet == true {
            storedDeadlineKind = occurrence?.overrideDeadlineKindRaw
                .flatMap(TaskDeadlineKind.init(rawValue:)) ?? .none
            storedDeadlineHour = occurrence?.overrideDeadlineHour
            storedDeadlineMinute = occurrence?.overrideDeadlineMinute
            storedAutoExpires = occurrence?.overrideAutoExpire ?? false
        } else {
            storedDeadlineKind = definition.deadlineKind
            storedDeadlineHour = definition.deadlineHour
            storedDeadlineMinute = definition.deadlineMinute
            storedAutoExpires = definition.autoExpires
        }
        deadlineKind = hasScheduledDate ? storedDeadlineKind : .none
        deadlineHour = storedDeadlineHour
        deadlineMinute = storedDeadlineMinute
        autoExpires = hasScheduledDate && storedAutoExpires
        if let overrideShortcutName = occurrence?.overrideShortcutName {
            // An empty override is a real value (no shortcut).
            shortcutName = overrideShortcutName.isEmpty
                ? nil : overrideShortcutName
        } else {
            shortcutName = definition.shortcutName
        }
        if occurrence?.overridePhotoSet == true {
            // Nil here means no photo for this occurrence.
            photoFileName = occurrence?.overridePhotoFileName
        } else {
            photoFileName = definition.photoFileName
        }
    }

    var timeText: String { String(format: "%d:%02d", hour, minute) }

    var deadlineTimeText: String {
        String(format: "%d:%02d", deadlineHour ?? 23, deadlineMinute ?? 59)
    }

    /// Short deadline label, e.g. "期限 その日の終わり". Nil when
    /// no deadline is set.
    var deadlineText: String? {
        switch deadlineKind {
        case .none: return nil
        case .endOfDay: return "期限 その日の終わり"
        case .time: return "期限 \(deadlineTimeText)"
        }
    }

    /// The real moment the scheduled start time for an occurrence
    /// on `effectiveDay` arrives. Nil when no start time is set.
    func scheduledStartDate(effectiveDay: Date,
                            boundary: DayBoundary) -> Date? {
        guard hasStartTime, hasScheduledDate else { return nil }
        return boundary.notificationStart(
            scheduledDay: effectiveDay, hour: hour, minute: minute)
    }

    /// The real moment the deadline for an occurrence on
    /// `effectiveDay` passes. Nil when no deadline is set.
    func deadlineDate(effectiveDay: Date, boundary: DayBoundary) -> Date? {
        guard hasScheduledDate else { return nil }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: effectiveDay)
        switch deadlineKind {
        case .none:
            return nil
        case .endOfDay:
            // The end of the logical day is the start of the next one.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else {
                return nil
            }
            return boundary.actualStart(ofLogicalDay: next)
        case .time:
            return boundary.notificationStart(
                scheduledDay: day,
                hour: deadlineHour ?? 23,
                minute: deadlineMinute ?? 59
            )
        }
    }
}

/// The editable values of one occurrence, as the occurrence
/// editor and the manual-creation screen hand them back:
/// name, tag, start-time presence and time, estimate,
/// deadline kind and time, automatic expiry, memo, shortcut
/// name / URL, and the day the occurrence belongs to.
typealias TaskOccurrenceEditValues = (
    text: String, tags: [String], hasStartTime: Bool,
    hour: Int, minute: Int, estimateMinutes: Int?,
    deadlineKind: TaskDeadlineKind, deadlineHour: Int?,
    deadlineMinute: Int?, autoExpire: Bool, memo: String,
    shortcutName: String, effectiveDay: Date?
)

struct TaskCardData: Identifiable, Equatable {
    var occurrence: TaskOccurrence
    /// The definition this occurrence is shown with: the latest
    /// definition while it is pending, or the frozen version's
    /// definition once it has finished or its definition was
    /// deleted. Callers never need to look the definition up
    /// again (and must not: the active definition may differ
    /// or no longer exist).
    var definition: TaskDefinition
    /// True when `definition` is a frozen version, not the
    /// latest definition. Editing such a card edits only this
    /// occurrence's overrides; there is no repeat definition
    /// behind it to edit or resume.
    var usesFrozenDefinition: Bool = false

    var id: UUID { occurrence.id }
    var isPending: Bool { occurrence.status == .pending }
    var isCompleted: Bool { occurrence.status == .completed }
    /// また今度. A dateless or one-off
    /// occurrence stays pending and is only out of
    /// today's targets, like a site, returning
    /// tomorrow; a repeat occurrence ends as
    /// `.skipped`. See `staysPendingWhenSkipped`.
    var isSkipped: Bool {
        occurrence.status == .skipped
            || (isPending
                && occurrence.staysPendingWhenSkipped(
                    definition: definition)
                && occurrence.skippedAt.map {
                    DayBoundary.isSameLogicalDay($0, Date())
                } ?? false)
    }
    /// Pending and counting as remaining today: not done,
    /// not また今度, not expired.
    var isRemainingToday: Bool { isPending && !isSkipped }
    var isExpired: Bool { occurrence.status == .expired }

    /// Definition values with this occurrence's overrides applied.
    var effective: EffectiveTaskValues {
        EffectiveTaskValues(definition: definition, occurrence: occurrence)
    }

    /// The memo this occurrence shows (override memo, or the
    /// definition memo plus this occurrence's extra memo).
    var displayMemo: String { effective.memo }

    /// A copy of this card's definition carrying the values
    /// this occurrence actually shows: name, tag, memo (the
    /// extra memo included), start time, deadline, estimate,
    /// shortcut and photo. The repeat settings stay exactly
    /// as the definition has them. A tag that is not in
    /// `validTags` (a deleted tag, for example) is dropped
    /// instead of being revived. Used to save a template
    /// from a card and as the basis of a new-task draft.
    func definitionWithEffectiveValues(
        validTags: [String]
    ) -> TaskDefinition {
        let values = effective
        var copy = definition
        copy.text = values.text
        copy.tags = TaskTags.ordered(
            values.tags.filter { validTags.contains($0) },
            by: validTags)
        copy.memo = values.memo
        // The stored start time / deadline travel even while
        // dateless, so they come back when a date is entered.
        copy.hasStartTime = values.storedHasStartTime
        copy.hour = values.hour
        copy.minute = values.minute
        copy.deadlineKindRaw = values.storedDeadlineKind == .none
            ? nil : values.storedDeadlineKind.rawValue
        copy.deadlineHour = values.storedDeadlineHour
        copy.deadlineMinute = values.storedDeadlineMinute
        copy.autoExpire = values.storedAutoExpires
        if copy.repeatKind == .once {
            copy.hasScheduledDate = values.hasScheduledDate
        }
        copy.estimateMinutes = values.estimateMinutes
        copy.shortcutName = values.shortcutName
        copy.photoFileName = values.photoFileName
        return copy
    }

    /// A brand-new task definition drafted from this card:
    /// the effective values and the repeat settings, but a
    /// fresh ID, starting on the logical today with no end
    /// day, and none of the old task's history (previous
    /// actual time, skipped days, pause origin, deletion).
    /// A repeating draft starts enabled; a one-off draft
    /// keeps the one-off switch off, like a new task.
    func draftDefinition(validTags: [String]) -> TaskDefinition {
        var draft = definitionWithEffectiveValues(
            validTags: validTags)
        draft.id = UUID()
        // A dateless draft stays dateless; its anchor is
        // today, like a task created with a blank date.
        draft.startDay = Calendar.current.startOfDay(
            for: DayBoundary.current.logicalDate(for: Date()))
        draft.endDay = nil
        draft.isEnabled = draft.repeatKind != .once
        draft.createdAt = Date()
        draft.lastActualSeconds = nil
        draft.skippedScheduledDays = nil
        draft.originDefinitionID = nil
        draft.deletedAt = nil
        return draft
    }

    /// Estimate against actual, like "30→45分 (+15)".
    /// Exact minutes stay short; a remainder or a sub-minute
    /// actual keeps its seconds, like
    /// "30→45分30秒 (+15分30秒)" or "30→45秒 (-29分15秒)".
    /// Nil without a positive estimate or an actual time.
    var estimateActualText: String? {
        guard let estimate = effective.estimateMinutes,
              estimate > 0,
              let actualSeconds = occurrence.actualSeconds
        else { return nil }
        let actual = max(0, actualSeconds)
        let difference = actual - estimate * 60
        func durationText(_ seconds: Int) -> String {
            if seconds < 60 { return "\(seconds)秒" }
            if seconds % 60 == 0 { return "\(seconds / 60)分" }
            return "\(seconds / 60)分\(seconds % 60)秒"
        }
        let differenceText: String
        if difference % 60 == 0 {
            // Whole minutes read as a plain signed number.
            differenceText = difference >= 0
                ? "+\(difference / 60)" : "\(difference / 60)"
        } else if difference > 0 {
            differenceText = "+\(durationText(difference))"
        } else {
            differenceText = "-\(durationText(-difference))"
        }
        return "\(estimate)→\(durationText(actual)) (\(differenceText))"
    }

    /// Whether this card passes a 目安超過 (estimate overrun)
    /// filter. A nil threshold passes everything. Otherwise
    /// only a normally completed occurrence with a positive
    /// estimate and an actual time can pass: a threshold of
    /// zero means "over the estimate at all", and any other
    /// threshold (negative included) means the overrun is
    /// at least that many seconds.
    func matchesEstimateOverrun(
        thresholdSeconds: Int?
    ) -> Bool {
        guard let thresholdSeconds else { return true }
        guard isCompleted,
              occurrence.pausedCompletion != true,
              let estimate = effective.estimateMinutes,
              estimate > 0,
              let actualSeconds = occurrence.actualSeconds
        else { return false }
        if thresholdSeconds == 0 {
            return actualSeconds > estimate * 60
        }
        return actualSeconds - estimate * 60 >= thresholdSeconds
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
    /// Every task tag a task made from this template
    /// starts with; empty is タグなし.
    var tags: [String]
    /// The first tag, as older versions read it.
    var tag: String {
        get { tags.first ?? "" }
        set { tags = TaskTags.normalized(newValue) }
    }
    /// Default task text filled in when the template is picked.
    var text: String
    var memo: String
    var hour: Int
    var minute: Int
    var repeatKind: TaskRepeatKind
    var weekdays: [Int]
    var monthDay: Int
    var intervalValue: Int
    /// Month for `.yearly` and the normal-day shift, carried
    /// like the other task fields. Optional so older templates
    /// decode as having neither.
    var yearMonth: Int?
    var normalDayShiftRaw: String?
    /// The 過ごし方 id for a day-style repeat, carried like
    /// the other task fields. Optional so older templates
    /// decode as naming none.
    var repeatStyleID: String?
    var estimateMinutes: Int?
    var skipNextIfPendingExists: Bool?
    /// Start-time / deadline settings, carried like the other task
    /// fields. Optional so older templates decode with a start time
    /// and no deadline.
    var hasStartTime: Bool?
    var deadlineKindRaw: String?
    var deadlineHour: Int?
    var deadlineMinute: Int?
    var autoExpire: Bool?
    /// File name in TaskPhotoStore. A template saved from a task
    /// shares the task's photo file; pruning keeps files referenced
    /// by either a definition or a template.
    var photoFileName: String?
    /// Shortcut name carried like the other task fields.
    /// Optional so older templates decode as having none.
    var shortcutName: String?
    /// Nil (older templates) or true means a task made from
    /// this template starts with a date (today, as before);
    /// false means its date field starts blank.
    var hasScheduledDate: Bool?
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         tag: String = "",
         tags: [String]? = nil,
         text: String,
         memo: String = "",
         hour: Int = 9,
         minute: Int = 0,
         repeatKind: TaskRepeatKind = .once,
         weekdays: [Int] = [],
         monthDay: Int = 1,
         intervalValue: Int = 1,
         yearMonth: Int? = nil,
         normalDayShift: TaskNormalDayShift = .none,
         repeatStyleID: String? = nil,
         estimateMinutes: Int? = nil,
         skipNextIfPendingExists: Bool? = true,
         photoFileName: String? = nil,
         createdAt: Date = Date(),
         hasStartTime: Bool? = nil,
         deadlineKind: TaskDeadlineKind = .none,
         deadlineHour: Int? = nil,
         deadlineMinute: Int? = nil,
         autoExpire: Bool? = nil,
         shortcutName: String? = nil,
         hasScheduledDate: Bool? = nil) {
        self.id = id
        self.name = name
        self.tags = TaskTags.normalized(tags ?? [tag])
        self.text = text
        self.memo = memo
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.repeatKind = repeatKind
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        self.monthDay = min(max(monthDay, 1), 31)
        self.intervalValue = max(intervalValue, 1)
        self.yearMonth = yearMonth.map { min(max($0, 1), 12) }
        self.normalDayShiftRaw = normalDayShift == .none
            ? nil : normalDayShift.rawValue
        self.repeatStyleID = normalizedRepeatStyleID(
            repeatStyleID)
        self.estimateMinutes = estimateMinutes.map { min(max($0, 0), 1440) }
        self.skipNextIfPendingExists = skipNextIfPendingExists
        self.photoFileName = photoFileName
        self.createdAt = createdAt
        self.hasStartTime = hasStartTime
        self.deadlineKindRaw = deadlineKind == .none ? nil : deadlineKind.rawValue
        self.deadlineHour = deadlineHour.map { min(max($0, 0), 23) }
        self.deadlineMinute = deadlineMinute.map { min(max($0, 0), 59) }
        self.autoExpire = autoExpire
        let trimmedShortcut = shortcutName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.shortcutName = (trimmedShortcut?.isEmpty ?? true)
            ? nil : trimmedShortcut
        self.hasScheduledDate = hasScheduledDate
    }

    init(name: String, from definition: TaskDefinition) {
        self.init(
            name: name,
            tags: definition.tags,
            text: definition.text,
            memo: definition.memo,
            hour: definition.hour,
            minute: definition.minute,
            repeatKind: definition.repeatKind,
            weekdays: definition.weekdays,
            monthDay: definition.monthDay,
            intervalValue: definition.intervalValue,
            yearMonth: definition.yearMonth,
            normalDayShift: definition.normalDayShift,
            repeatStyleID: definition.repeatStyleID,
            estimateMinutes: definition.estimateMinutes,
            skipNextIfPendingExists: definition.skipNextIfPendingExists,
            photoFileName: definition.photoFileName,
            hasStartTime: definition.hasStartTime,
            deadlineKind: definition.deadlineKind,
            deadlineHour: definition.deadlineHour,
            deadlineMinute: definition.deadlineMinute,
            autoExpire: definition.autoExpire,
            shortcutName: definition.shortcutName,
            hasScheduledDate: definition.hasScheduledDate
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, tag, tags, text, memo, hour, minute, repeatKind
        case weekdays, monthDay, intervalValue, yearMonth, normalDayShiftRaw
        case repeatStyleID, estimateMinutes
        case skipNextIfPendingExists, hasStartTime, deadlineKindRaw
        case deadlineHour, deadlineMinute, autoExpire, photoFileName
        case shortcutName, hasScheduledDate, createdAt
    }

    /// Tolerant decoding, like the definition: a missing or
    /// mistyped field falls back to that field's initial value
    /// only. Optional fields are legitimately absent in older
    /// templates, so their absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(UUID.self, forKey: .id,
                                default: UUID(), label: "テンプレートのID")
        name = container.tolerant(String.self, forKey: .name,
                                  default: "", label: "テンプレートの名前")
        if let decoded = container.tolerantOptionalArray(
            String.self, forKey: .tags,
            label: "テンプレートのタグ", recordMissing: false) {
            tags = TaskTags.normalized(decoded)
        } else {
            tags = TaskTags.normalized(container.tolerant(
                String.self, forKey: .tag,
                default: "", label: "テンプレートのタグ"))
        }
        text = container.tolerant(String.self, forKey: .text,
                                  default: "", label: "テンプレートのタスク名")
        memo = container.tolerant(String.self, forKey: .memo,
                                  default: "", label: "テンプレートのメモ")
        hour = container.tolerantInt(
            forKey: .hour, default: 9, label: "テンプレートの開始時",
            range: 0...23)
        minute = container.tolerantInt(
            forKey: .minute, default: 0, label: "テンプレートの開始分",
            range: 0...59)
        repeatKind = container.tolerant(TaskRepeatKind.self, forKey: .repeatKind,
                                        default: .once, label: "テンプレートの繰り返し")
        weekdays = Array(Set(container.tolerantIntArray(
            forKey: .weekdays, label: "テンプレートの曜日",
            range: 1...7))).sorted()
        monthDay = container.tolerantInt(
            forKey: .monthDay, default: 1,
            label: "テンプレートの毎月の日", range: 1...31)
        intervalValue = container.tolerantInt(
            forKey: .intervalValue, default: 1,
            label: "テンプレートの間隔", range: 1...Int.max)
        yearMonth = container.tolerantOptionalInt(
            forKey: .yearMonth, label: "テンプレートの毎年の月",
            range: 1...12)
        normalDayShiftRaw = container.tolerantOptional(
            String.self, forKey: .normalDayShiftRaw,
            label: "テンプレートの通常の日へのずらし", recordMissing: false)
        repeatStyleID = normalizedRepeatStyleID(
            container.tolerantOptional(
                String.self, forKey: .repeatStyleID,
                label: "テンプレートの繰り返しの過ごし方",
                recordMissing: false))
        estimateMinutes = container.tolerantOptionalInt(
            forKey: .estimateMinutes, label: "テンプレートの目安時間",
            range: 0...1440)
        skipNextIfPendingExists = container.tolerantOptional(
            Bool.self, forKey: .skipNextIfPendingExists,
            label: "テンプレートの未完了時の次回スキップ", recordMissing: false)
        hasStartTime = container.tolerantOptional(
            Bool.self, forKey: .hasStartTime, label: "テンプレートの開始時間の有無",
            recordMissing: false)
        deadlineKindRaw = container.tolerantOptional(
            String.self, forKey: .deadlineKindRaw, label: "テンプレートの期限の種類",
            recordMissing: false)
        deadlineHour = container.tolerantOptionalInt(
            forKey: .deadlineHour, label: "テンプレートの期限の時",
            range: 0...23)
        deadlineMinute = container.tolerantOptionalInt(
            forKey: .deadlineMinute, label: "テンプレートの期限の分",
            range: 0...59)
        autoExpire = container.tolerantOptional(
            Bool.self, forKey: .autoExpire, label: "テンプレートの期限切れ自動終了",
            recordMissing: false)
        photoFileName = container.tolerantOptional(
            String.self, forKey: .photoFileName, label: "テンプレートの写真",
            recordMissing: false)
        let trimmedShortcut = container.tolerantOptional(
            String.self, forKey: .shortcutName, label: "テンプレートのショートカット名",
            recordMissing: false)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        shortcutName = (trimmedShortcut?.isEmpty ?? true) ? nil : trimmedShortcut
        hasScheduledDate = container.tolerantOptional(
            Bool.self, forKey: .hasScheduledDate,
            label: "テンプレートの日付の有無", recordMissing: false)
        createdAt = container.tolerant(Date.self, forKey: .createdAt,
                                       default: Date(), label: "テンプレートの作成日時")
    }

    /// Writes the combination as `tags` and its first
    /// entry as the single `tag` older versions read.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(tag, forKey: .tag)
        try container.encode(tags, forKey: .tags)
        try container.encode(text, forKey: .text)
        try container.encode(memo, forKey: .memo)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        try container.encode(repeatKind, forKey: .repeatKind)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(monthDay, forKey: .monthDay)
        try container.encode(intervalValue, forKey: .intervalValue)
        try container.encodeIfPresent(yearMonth, forKey: .yearMonth)
        try container.encodeIfPresent(
            normalDayShiftRaw, forKey: .normalDayShiftRaw)
        try container.encodeIfPresent(
            repeatStyleID, forKey: .repeatStyleID)
        try container.encodeIfPresent(
            estimateMinutes, forKey: .estimateMinutes)
        try container.encodeIfPresent(
            skipNextIfPendingExists,
            forKey: .skipNextIfPendingExists)
        try container.encodeIfPresent(
            hasStartTime, forKey: .hasStartTime)
        try container.encodeIfPresent(
            deadlineKindRaw, forKey: .deadlineKindRaw)
        try container.encodeIfPresent(
            deadlineHour, forKey: .deadlineHour)
        try container.encodeIfPresent(
            deadlineMinute, forKey: .deadlineMinute)
        try container.encodeIfPresent(autoExpire, forKey: .autoExpire)
        try container.encodeIfPresent(
            photoFileName, forKey: .photoFileName)
        try container.encodeIfPresent(
            shortcutName, forKey: .shortcutName)
        try container.encodeIfPresent(
            hasScheduledDate, forKey: .hasScheduledDate)
        try container.encode(createdAt, forKey: .createdAt)
    }

    var skipsNextIfPendingExists: Bool { skipNextIfPendingExists ?? true }

    var hasStartTimeValue: Bool { hasStartTime ?? true }

    var hasScheduledDateValue: Bool { hasScheduledDate ?? true }

    var deadlineKind: TaskDeadlineKind {
        deadlineKindRaw.flatMap(TaskDeadlineKind.init(rawValue:)) ?? .none
    }

    var timeText: String { String(format: "%d:%02d", hour, minute) }

    /// The repeat settings as the value shared with reminders.
    /// A template has no start or end day of its own; those are
    /// chosen when a task is made from it.
    var repeatSchedule: RepeatSchedule {
        RepeatSchedule(
            kind: repeatKind, weekdays: weekdays,
            monthDay: monthDay, intervalValue: intervalValue,
            yearMonth: yearMonth,
            styleID: repeatStyleID,
            normalDayShift: normalDayShiftRaw
                .flatMap(TaskNormalDayShift.init(rawValue:)) ?? .none,
            hasScheduledDate: hasScheduledDate)
    }

    var normalDayShift: TaskNormalDayShift {
        repeatSchedule.normalDayShift
    }

    var repeatText: String { repeatSchedule.repeatText }

    /// One-line summary for the template list, e.g. "仕事・平日 9:00・目安30分".
    var summaryText: String {
        var parts = [tags.joined(separator: "・"), repeatText]
        let datelessOneOff = repeatKind == .once && !hasScheduledDateValue
        if hasStartTimeValue, !datelessOneOff { parts.append(timeText) }
        switch datelessOneOff ? .none : deadlineKind {
        case .none: break
        case .endOfDay: parts.append("期限 その日の終わり")
        case .time:
            parts.append(String(format: "期限 %d:%02d",
                                deadlineHour ?? 23, deadlineMinute ?? 59))
        }
        if let estimateMinutes { parts.append("目安\(estimateMinutes)分") }
        return parts.filter { !$0.isEmpty }.joined(separator: "・")
    }
}

/// Defaults for a brand-new task, shared by the add screen
/// and by parameter additions (link / Shortcut) that leave
/// the fields unspecified: a start time set to the current
/// time, and a 10-minute estimate. Existing tasks, repeat
/// settings and templates keep their recorded values; these
/// defaults only seed a new task.
enum NewTaskDefaults {
    static let hasStartTime = true
    static let hasEstimate = true
    static let estimateMinutes = 10

    static func startHourMinute(now: Date = Date())
        -> (hour: Int, minute: Int) {
        let calendar = Calendar.current
        return (calendar.component(.hour, from: now),
                calendar.component(.minute, from: now))
    }
}

// MARK: - Adding a task from parameters

/// Values for adding a task from outside the ordinary editor: a
/// `mainichi-chotto://add-task?...` link or the Shortcuts action.
/// Both go through the same task addition as manual entry; the
/// parameters only fill in the same fields. Nothing is checked for
/// duplicates, so adding the same task again makes another copy.
struct TaskAddParameters {
    var title: String = ""
    var memo: String = ""
    var estimateMinutes: Int?
    /// Scheduled (logical) day. Nil means no date was
    /// specified, so the task is created with a blank date
    /// (the receipt day stays as its anchor). This replaces
    /// the old "omitted means today" reading.
    var scheduledDay: Date?
    /// One tag name as specified (a Shortcut, or the
    /// single `tag` of a link). Nil means unspecified,
    /// which takes the task default tags
    /// (追加時の既定タグ), like the ordinary add
    /// screen; an empty name is the explicit
    /// 「タグなし」 and stays tagless. A specified tag
    /// that does not exist as a task tag is ignored
    /// and the task is added with no tag; no new tag
    /// is created and the defaults are not applied.
    var tag: String?
    /// The whole tag combination a send link carries.
    /// When present it decides the tags (each name the
    /// receiving side does not hold as a task tag is
    /// dropped, and no new tag is created); the single
    /// `tag` beside it is the first of the combination,
    /// for an older version reading the same link.
    var tags: [String]?
    var deadlineKind: TaskDeadlineKind = .none
    var deadlineHour: Int?
    var deadlineMinute: Int?
    var autoExpire: Bool = false
    var repeatKind: TaskRepeatKind = .once
    var weekdays: [Int] = []
    /// Nil means unspecified: the day of the month on which the
    /// parameters are received is used, like the add screen.
    var monthDay: Int?
    var intervalValue: Int = 1
    /// Month for a yearly repeat. Nil means unspecified: the
    /// scheduled day's month is used.
    var yearMonth: Int?
    var normalDayShift: TaskNormalDayShift = .none
    /// The 過ごし方 id for a day-style repeat, 通常の日
    /// and 休みの日 included. Nil means unspecified, so
    /// such a repeat names no style and lands on no day,
    /// like one saved without a choice.
    var repeatStyleID: String?
    var endDay: Date?
    /// Start time within the scheduled day. Nil means no start time.
    var startHour: Int?
    var startMinute: Int?
    var skipNextIfPendingExists: Bool = true

    /// Parses `mainichi-chotto://add-task?title=...&...` query
    /// items. Recognised keys: title (required), memo, estimate
    /// (minutes), date (yyyy-MM-dd), tag, deadline
    /// (none / endOfDay / HH:mm), autoExpire (1/0), repeat (once /
    /// daily / dayStyle / weekdays / weekends / weekly /
    /// monthly / monthlyWeekday / monthlyDayStyle /
    /// monthlyLastDayStyle / monthlyLastDay / yearly /
    /// everyDays / everyWeeks), weekdays (comma-separated
    /// 1=Sunday...7=Saturday), monthDay, interval, yearMonth,
    /// shift (none / forward / backward), styleID (the
    /// 過ごし方 id for a day-style repeat), endDate
    /// (yyyy-MM-dd), startTime (HH:mm; omit for no start time),
    /// skipNextIfPending (1/0). Unknown keys and unparsable values
    /// are ignored, like an ordinary parameter fill-in.
    init?(url: URL) {
        guard url.scheme == "mainichi-chotto", url.host == "add-task" else {
            return nil
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        var values: [String: String] = [:]
        for item in items {
            if let value = item.value { values[item.name] = value }
        }
        title = (values["title"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        memo = values["memo"] ?? ""
        estimateMinutes = values["estimate"].flatMap(Int.init)
        scheduledDay = values["date"].flatMap(Self.parseDay)
        tag = values["tag"]
        let tagItems = items.filter { $0.name == "tags" }
            .compactMap(\.value)
        tags = tagItems.isEmpty ? nil : tagItems
        if let deadline = values["deadline"] {
            switch deadline {
            case "none", "":
                deadlineKind = .none
            case "endOfDay":
                deadlineKind = .endOfDay
            default:
                if let time = Self.parseTime(deadline) {
                    deadlineKind = .time
                    deadlineHour = time.hour
                    deadlineMinute = time.minute
                }
            }
        }
        autoExpire = Self.parseBool(values["autoExpire"]) ?? false
        if let repeatRaw = values["repeat"],
           let kind = TaskRepeatKind(rawValue: repeatRaw) {
            repeatKind = kind
        }
        if let weekdaysRaw = values["weekdays"] {
            weekdays = weekdaysRaw.split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        monthDay = values["monthDay"].flatMap(Int.init)
        intervalValue = values["interval"].flatMap(Int.init) ?? 1
        yearMonth = values["yearMonth"].flatMap(Int.init)
        if let shiftRaw = values["shift"],
           let shift = TaskNormalDayShift(rawValue: shiftRaw) {
            normalDayShift = shift
        }
        repeatStyleID = normalizedRepeatStyleID(values["styleID"])
        endDay = values["endDate"].flatMap(Self.parseDay)
        if let startTime = values["startTime"],
           let time = Self.parseTime(startTime) {
            startHour = time.hour
            startMinute = time.minute
        }
        skipNextIfPendingExists =
            Self.parseBool(values["skipNextIfPending"]) ?? true
    }

    init() {}

    /// The add-task link carrying these parameters, the
    /// inverse of `init?(url:)` above: the same keys, with
    /// a value left out only where the parser's default
    /// already means the same thing. A specified empty tag
    /// is written as `tag=` so it stays "no tag" on the
    /// receiving side too. The 過ごし方 id is written
    /// only for 通常の日 / 休みの日, whose ids are the
    /// same on every device; an added style's id names a
    /// style on this device only, so a link carrying it
    /// would land on no day elsewhere (the sending screen
    /// refuses those repeats instead).
    func linkURL() -> URL? {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "title", value: title)
        ]
        if !memo.isEmpty {
            items.append(URLQueryItem(name: "memo", value: memo))
        }
        if let estimateMinutes {
            items.append(URLQueryItem(
                name: "estimate", value: String(estimateMinutes)))
        }
        if let scheduledDay {
            items.append(URLQueryItem(
                name: "date", value: Self.dayText(scheduledDay)))
        }
        if let tag {
            items.append(URLQueryItem(name: "tag", value: tag))
        }
        // The whole combination, one `tags` item each,
        // beside the single `tag` above: a version that
        // knows combinations reads these, an older one
        // ignores them and keeps the single first tag.
        for name in tags ?? [] {
            items.append(URLQueryItem(name: "tags", value: name))
        }
        switch deadlineKind {
        case .none:
            break
        case .endOfDay:
            items.append(URLQueryItem(
                name: "deadline", value: "endOfDay"))
        case .time:
            items.append(URLQueryItem(
                name: "deadline",
                value: Self.timeText(hour: deadlineHour ?? 23,
                                     minute: deadlineMinute ?? 59)))
        }
        if autoExpire {
            items.append(URLQueryItem(
                name: "autoExpire", value: "1"))
        }
        if repeatKind != .once {
            items.append(URLQueryItem(
                name: "repeat", value: repeatKind.rawValue))
        }
        if repeatKind.isDayStyleKind,
           let repeatStyleID,
           repeatStyleID == DayKind.normal.rawValue
            || repeatStyleID == DayKind.rest.rawValue {
            items.append(URLQueryItem(
                name: "styleID", value: repeatStyleID))
        }
        if !weekdays.isEmpty {
            items.append(URLQueryItem(
                name: "weekdays",
                value: weekdays.map(String.init)
                    .joined(separator: ",")))
        }
        if let monthDay {
            items.append(URLQueryItem(
                name: "monthDay", value: String(monthDay)))
        }
        if intervalValue != 1 {
            items.append(URLQueryItem(
                name: "interval", value: String(intervalValue)))
        }
        if let yearMonth {
            items.append(URLQueryItem(
                name: "yearMonth", value: String(yearMonth)))
        }
        if normalDayShift != .none {
            items.append(URLQueryItem(
                name: "shift", value: normalDayShift.rawValue))
        }
        if let endDay {
            items.append(URLQueryItem(
                name: "endDate", value: Self.dayText(endDay)))
        }
        if let startHour {
            items.append(URLQueryItem(
                name: "startTime",
                value: Self.timeText(hour: startHour,
                                     minute: startMinute ?? 0)))
        }
        if !skipNextIfPendingExists {
            items.append(URLQueryItem(
                name: "skipNextIfPending", value: "0"))
        }
        var components = URLComponents()
        components.scheme = "mainichi-chotto"
        components.host = "add-task"
        components.queryItems = items
        return components.url
    }

    private static func dayText(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(
            from: Calendar.current.startOfDay(for: day))
    }

    private static func timeText(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }

    static func parseDay(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: text) else { return nil }
        return Calendar.current.startOfDay(for: date)
    }

    static func parseTime(_ text: String) -> (hour: Int, minute: Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else {
            return nil
        }
        return (hour, minute)
    }

    static func parseBool(_ text: String?) -> Bool? {
        switch text?.lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return nil
        }
    }

    /// Builds the definition, resolving the tags against
    /// the existing task tags in category order. Only
    /// names held as task tags here are attached, in
    /// this side's tag-list order; a missing or normal
    /// tag is dropped and no new tag is created.
    /// Unspecified tags (neither `tags` nor `tag`
    /// given) take the task default tags through the
    /// one `DefaultTags` decision; a specified empty
    /// tag stays タグなし.
    func makeDefinition(taskTagsInOrder: [String], now: Date = Date()) -> TaskDefinition {
        let resolvedTags: [String]
        if tags == nil, tag == nil {
            resolvedTags = DefaultTags.initialTags(
                .task, available: taskTagsInOrder)
        } else {
            let specified = tags ?? tag.map { [$0] } ?? []
            resolvedTags = TaskTags.ordered(
                specified.filter {
                    taskTagsInOrder.contains(
                        $0.trimmingCharacters(
                            in: .whitespacesAndNewlines))
                },
                by: taskTagsInOrder)
        }
        // Outside parameters are validated before they become a
        // task: lengths are capped, numbers are clamped to sane
        // ranges, and dates are kept within ten years either way.
        // Adding a task is the only thing these parameters can do.
        let calendar = Calendar.current
        let today = DayBoundary.current.logicalDate(for: now)
        func clampedDay(_ date: Date?) -> Date? {
            guard let date else { return nil }
            let start = calendar.startOfDay(for: date)
            let earliest = calendar.date(byAdding: .year, value: -10, to: today) ?? today
            let latest = calendar.date(byAdding: .year, value: 10, to: today) ?? today
            return min(max(start, earliest), latest)
        }
        let specifiedDay = clampedDay(scheduledDay)
        let day = specifiedDay ?? today
        let validEndDay = clampedDay(endDay).flatMap {
            specifiedDay == nil || $0 >= day ? $0 : nil
        }
        // Unspecified (or unusable) fields take the new-task
        // defaults, like the add screen: start time on at the
        // current time, estimate on at 10 minutes. Specified
        // values are kept as given.
        let validEstimate = estimateMinutes.flatMap {
            (1...10080).contains($0) ? $0 : nil
        } ?? NewTaskDefaults.estimateMinutes
        let defaultStart = NewTaskDefaults.startHourMinute(now: now)
        var validWeekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        // Weekday-specified / monthly repeats without a specified
        // weekday or day use the receipt day, like the add screen,
        // so no task that never occurs is created.
        if validWeekdays.isEmpty {
            validWeekdays = [calendar.component(.weekday, from: today)]
        }
        let resolvedMonthDay = monthDay ?? calendar.component(.day, from: today)
        return TaskDefinition(
            tags: resolvedTags,
            text: String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)),
            memo: String(memo.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000)),
            hour: startHour.map { min(max($0, 0), 23) }
                ?? defaultStart.hour,
            minute: startMinute.map { min(max($0, 0), 59) }
                ?? (startHour == nil ? defaultStart.minute : 0),
            repeatKind: repeatKind,
            weekdays: validWeekdays,
            monthDay: min(max(resolvedMonthDay, 1), 31),
            intervalValue: min(max(intervalValue, 1), 365),
            yearMonth: yearMonth.map { min(max($0, 1), 12) }
                ?? calendar.component(.month, from: day),
            normalDayShift: normalDayShift,
            repeatStyleID: repeatStyleID,
            startDay: day,
            hasScheduledDate: specifiedDay != nil,
            endDay: validEndDay,
            isEnabled: repeatKind != .once,
            createdAt: now,
            estimateMinutes: validEstimate,
            skipNextIfPendingExists: skipNextIfPendingExists,
            hasStartTime: NewTaskDefaults.hasStartTime,
            deadlineKind: deadlineKind,
            deadlineHour: deadlineHour.map { min(max($0, 0), 23) },
            deadlineMinute: deadlineMinute.map { min(max($0, 0), 59) },
            autoExpire: autoExpire
        )
    }
}

/// The one add-task link builder every send entrance
/// shares: 「タスクを送る」 from an occurrence,
/// 「繰り返しタスクを送る」 from the repeat editor, and
/// the same from the repeating list's long-press menu.
/// The link carries the definition's own values; the
/// occurrence entrance then overwrites the fields this
/// occurrence changed. A repeat naming an added
/// 過ごし方 cannot be sent: its id names a style on this
/// device only, so the reason is shown instead. 通常の日
/// and 休みの日 repeats travel in the same named-style
/// form, their ids being the same everywhere. The photo and
/// the shortcut name never travel. An end day already
/// past is left out, so the repeat starts usable on the
/// other side instead of already ended; the start day
/// travels as it is (blank stays blank, so the receipt
/// day anchors the counting there).
enum TaskSendLink {
    static func parameters(
        for definition: TaskDefinition,
        tagOrder: [String] = [],
        now: Date = Date()
    ) -> TaskAddParameters {
        var parameters = TaskAddParameters()
        parameters.title = definition.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        parameters.memo = definition.memo
        parameters.estimateMinutes = definition.estimateMinutes
        parameters.scheduledDay = definition.hasScheduledDateValue
            ? definition.startDay : nil
        // The whole combination travels, in tag-list
        // order where the caller knows it, so the single
        // `tag` an older version reads is the topmost
        // one. Specified even when empty, so a tagless
        // task stays tagless.
        let orderedTags = tagOrder.isEmpty
            ? definition.tags
            : TaskTags.ordered(definition.tags, by: tagOrder)
        parameters.tags = orderedTags
        parameters.tag = orderedTags.first ?? ""
        parameters.deadlineKind = definition.deadlineKind
        if definition.deadlineKind == .time {
            parameters.deadlineHour = definition.deadlineHour
            parameters.deadlineMinute = definition.deadlineMinute
        }
        parameters.autoExpire =
            definition.deadlineKind != .none
            && definition.autoExpires
        parameters.repeatKind = definition.repeatKind
        parameters.repeatStyleID = definition.repeatStyleID
        parameters.weekdays = definition.weekdays
        parameters.monthDay = definition.monthDay
        parameters.intervalValue = definition.intervalValue
        parameters.yearMonth = definition.yearMonthValue
        parameters.normalDayShift = definition.normalDayShift
        if let endDay = definition.endDay,
           Calendar.current.startOfDay(for: endDay)
               >= DayBoundary.current.logicalDate(for: now) {
            parameters.endDay = endDay
        }
        if definition.hasStartTimeValue {
            parameters.startHour = definition.hour
            parameters.startMinute = definition.minute
        }
        parameters.skipNextIfPendingExists =
            definition.skipsNextIfPendingExists
        return parameters
    }

    /// The link text for a definition, or nil when this
    /// repeat cannot be sent (it names an added
    /// 過ごし方, whose id is this device's own).
    static func linkText(
        for definition: TaskDefinition,
        tagOrder: [String] = []
    ) -> String? {
        guard !definition.repeatKind
            .namesDeviceLocalDayStyle(
                styleID: definition.repeatStyleID) else {
            return nil
        }
        return parameters(for: definition, tagOrder: tagOrder)
            .linkURL()?.absoluteString
    }
}

/// The share sheet and the cannot-send reason every send
/// entrance presents the same way: the link text alone,
/// which LINE sends as a tappable link and AirDrop
/// carries as text.
struct TaskSendLinkPresentation: ViewModifier {
    let title: String
    @Binding var shareLinkText: String?
    @Binding var showingUnavailable: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { shareLinkText != nil },
                set: { if !$0 { shareLinkText = nil } }
            )) {
                if let shareLinkText {
                    TaskLinkShareSheet(items: [shareLinkText])
                }
            }
            .alert(title, isPresented: $showingUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("増やした過ごし方を使う繰り返しのタスクは送れません。過ごし方のIDが端末ごとに違うため、相手の端末ではどの日にも出てこなくなります。")
            }
    }
}

extension View {
    func taskSendLinkPresentation(
        title: String,
        shareLinkText: Binding<String?>,
        showingUnavailable: Binding<Bool>
    ) -> some View {
        modifier(TaskSendLinkPresentation(
            title: title,
            shareLinkText: shareLinkText,
            showingUnavailable: showingUnavailable))
    }
}

// MARK: - Store

/// The part of a task backup that the older `TaskBackup`
/// shape has no fields for: deleted definitions, the frozen
/// definition versions finished / left-behind occurrences
/// point at, and the photo data those definitions and
/// versions reference (keyed by photo file name, so a file
/// shared by several of them travels once). The backup
/// format owner embeds this next to `TaskBackup`; importing
/// it is `TaskStore.importBackup(_:archive:replace:)`.
struct TaskDefinitionArchiveBackup: Codable, Equatable {
    var deletedDefinitions: [TaskDefinition] = []
    var versions: [TaskDefinitionVersion] = []
    var photoDataByFileName: [String: Data]? = nil

    init(deletedDefinitions: [TaskDefinition] = [],
         versions: [TaskDefinitionVersion] = [],
         photoDataByFileName: [String: Data]? = nil) {
        self.deletedDefinitions = deletedDefinitions
        self.versions = versions
        self.photoDataByFileName = photoDataByFileName
    }

    private enum CodingKeys: String, CodingKey {
        case deletedDefinitions, versions, photoDataByFileName
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deletedDefinitions = container.tolerantArray(
            TaskDefinition.self, forKey: .deletedDefinitions,
            label: "削除したタスク定義")
        versions = container.tolerantArray(
            TaskDefinitionVersion.self, forKey: .versions,
            label: "タスク定義の表示用コピー")
        photoDataByFileName = container.tolerantOptionalDictionary(
            Data.self, forKey: .photoDataByFileName,
            label: "削除したタスク・表示用コピーの写真")
    }
}


/// What reflecting a 通常の日／休みの日 change into today's
/// tasks would do, counted before the user chooses. Only
/// today's occurrences are ever created or removed by this;
/// past days are remembered as skipped when the change makes
/// them newly scheduled, so no later generation backfills
/// them, and future occurrences are left alone (their
/// creation schedule and notifications follow the new
/// periods as before).
struct DayPeriodTaskReflectionPlan: Equatable {
    var day: Date
    var createDefinitionIDs: [UUID] = []
    var deleteOccurrenceIDs: [UUID] = []
    /// Occurrences that stopped being scheduled today but
    /// stay because they were started, edited, finished, or
    /// otherwise carry the user's own work.
    var keepCount: Int = 0

    var createCount: Int { createDefinitionIDs.count }
    var deleteCount: Int { deleteOccurrenceIDs.count }
    var isEmpty: Bool {
        createDefinitionIDs.isEmpty
            && deleteOccurrenceIDs.isEmpty && keepCount == 0
    }
}

@MainActor
final class TaskStore: ObservableObject {
    /// Bumped whenever the task data the list's
    /// filtering, sorting and tag counts are
    /// built from changes, so the list can hold
    /// its built snapshot across changes that
    /// touch none of it (a site update's stamps)
    /// and rebuild when a task actually changes.
    /// Not `@Published`: the change that bumped
    /// it already published, and readers only
    /// compare the value while drawing.
    /// Templates never reach the list, so they
    /// do not bump it.
    private(set) var listDataVersion = 0
    /// Only current task tags are stored; a missing tag is
    /// `.normal`. A deleted tag's row keeps its kind on the
    /// database side, so recreating the same name revives
    /// it as a task tag, and the tasks under it are never
    /// deleted with the tag.
    @Published var tagKinds: [String: TagKind] = [:] {
        didSet {
            if oldValue != tagKinds {
                listDataVersion += 1
            }
        }
    }
    /// Definitions that still exist. Deleted definitions are
    /// in `deletedDefinitions`, never mixed in here, so every
    /// existing list, count and generation loop that reads
    /// `definitions` keeps meaning "current tasks only".
    @Published var definitions: [TaskDefinition] = [] {
        didSet {
            if oldValue != definitions {
                listDataVersion += 1
            }
        }
    }
    /// Definitions the user deleted. They generate nothing
    /// new, but every occurrence they left behind (past,
    /// today, pending and future) stays and is shown from
    /// the version frozen at deletion time.
    @Published var deletedDefinitions: [TaskDefinition] = [] {
        didSet {
            if oldValue != deletedDefinitions {
                listDataVersion += 1
            }
        }
    }
    @Published var occurrences: [TaskOccurrence] = [] {
        didSet {
            if oldValue != occurrences {
                listDataVersion += 1
            }
        }
    }
    /// Frozen definition versions. A finished occurrence,
    /// and every occurrence left behind by a deleted
    /// definition, points at one of these. A version
    /// nothing points at any more is dropped by the
    /// load/save repair, so it never accumulates.
    @Published var definitionVersions: [TaskDefinitionVersion] = [] {
        didSet {
            if oldValue != definitionVersions {
                listDataVersion += 1
            }
        }
    }
    @Published var templates: [TaskTemplate] = []
    @Published var dayBoundaryMinutes: Int = 0 {
        didSet {
            if oldValue != dayBoundaryMinutes {
                listDataVersion += 1
            }
        }
    }

    /// The whole task state in one value, so the instance
    /// store and the nonisolated entrances (notification
    /// actions, Shortcut / Siri adds) run exactly the same
    /// load, repair, freeze and save code. Persistence is
    /// SQLite through `CoreDatabase`; the old UserDefaults
    /// JSON key is only read by the one-time migration on
    /// the database side.
    private struct State: Equatable {
        var tagKinds: [String: TagKind] = [:]
        var definitions: [TaskDefinition] = []
        var deletedDefinitions: [TaskDefinition] = []
        var occurrences: [TaskOccurrence] = []
        var versions: [TaskDefinitionVersion] = []
        var templates: [TaskTemplate] = []

        init(tagKinds: [String: TagKind] = [:],
             definitions: [TaskDefinition] = [],
             deletedDefinitions: [TaskDefinition] = [],
             occurrences: [TaskOccurrence] = [],
             versions: [TaskDefinitionVersion] = [],
             templates: [TaskTemplate] = []) {
            self.tagKinds = tagKinds
            self.definitions = definitions
            self.deletedDefinitions = deletedDefinitions
            self.occurrences = occurrences
            self.versions = versions
            self.templates = templates
        }

        init(_ data: CoreTaskData) {
            tagKinds = data.tagKinds
            definitions = data.definitions
            deletedDefinitions = data.deletedDefinitions
            occurrences = data.occurrences
            versions = data.versions
            templates = data.templates
        }

        var coreData: CoreTaskData {
            CoreTaskData(
                tagKinds: tagKinds,
                definitions: definitions,
                deletedDefinitions: deletedDefinitions,
                occurrences: occurrences,
                templates: templates,
                versions: versions)
        }

        /// Every definition that exists, deleted included.
        var allDefinitions: [TaskDefinition] {
            definitions + deletedDefinitions
        }

        func definition(id: UUID) -> TaskDefinition? {
            definitions.first { $0.id == id }
                ?? deletedDefinitions.first { $0.id == id }
        }

        func isDeletedDefinition(id: UUID) -> Bool {
            !definitions.contains { $0.id == id }
                && deletedDefinitions.contains { $0.id == id }
        }

        /// The definition an occurrence is shown and judged
        /// with: its frozen version when it has one (finished,
        /// or left behind by a deleted definition, or revived
        /// from one as a one-off), otherwise the latest
        /// definition. Nil only when neither exists, which
        /// the load/save repair prevents for stored data.
        func displayDefinition(
            for occurrence: TaskOccurrence
        ) -> TaskDefinition? {
            var result: TaskDefinition?
            if let versionID = occurrence.frozenVersionID,
               let version = versions.first(where: {
                   $0.id == versionID
               }) {
                result = version.definition
            } else {
                result = definition(id: occurrence.definitionID)
            }
            if occurrence.overridePhotoSet == true {
                result?.photoFileName =
                    occurrence.overridePhotoFileName
            }
            return result
        }

        func usesFrozenDefinition(
            _ occurrence: TaskOccurrence
        ) -> Bool {
            guard let versionID = occurrence.frozenVersionID
            else { return false }
            return versions.contains { $0.id == versionID }
        }

        /// Display definition for every occurrence, keyed by
        /// occurrence ID, built with dictionaries so callers
        /// that judge many occurrences (notifications,
        /// widget / Watch snapshots, records) do not each
        /// scan the versions.
        func displayDefinitionsByOccurrenceID()
            -> [UUID: TaskDefinition] {
            let versionsByID = Dictionary(
                versions.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            let definitionsByID = Dictionary(
                allDefinitions.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            var result: [UUID: TaskDefinition] = [:]
            for occurrence in occurrences {
                var definition: TaskDefinition?
                if let versionID = occurrence.frozenVersionID,
                   let version = versionsByID[versionID] {
                    definition = version.definition
                } else {
                    definition = definitionsByID[
                        occurrence.definitionID]
                }
                if occurrence.overridePhotoSet == true {
                    definition?.photoFileName =
                        occurrence.overridePhotoFileName
                }
                if let definition {
                    result[occurrence.id] = definition
                }
            }
            return result
        }

        func card(for occurrence: TaskOccurrence) -> TaskCardData? {
            guard let definition = displayDefinition(
                for: occurrence) else { return nil }
            return TaskCardData(
                occurrence: occurrence,
                definition: definition,
                usesFrozenDefinition: usesFrozenDefinition(
                    occurrence))
        }

        /// Lookup dictionaries for building many cards
        /// at once, so each occurrence does not scan
        /// the definitions and frozen versions again.
        /// Definitions keep `definition(id:)`'s order:
        /// active first, then deleted, first match
        /// winning in each.
        func cardLookups() -> (
            definitionsByID: [UUID: TaskDefinition],
            versionsByID: [UUID: TaskDefinitionVersion]
        ) {
            (
                definitionsByID: Dictionary(
                    allDefinitions.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }),
                versionsByID: Dictionary(
                    versions.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }))
        }

        /// `card(for:)` through `cardLookups()`: the
        /// same display definition (frozen version
        /// first, photo override applied) and the
        /// same frozen judgement, by dictionary.
        func card(
            for occurrence: TaskOccurrence,
            definitionsByID: [UUID: TaskDefinition],
            versionsByID: [UUID: TaskDefinitionVersion]
        ) -> TaskCardData? {
            var definition: TaskDefinition?
            var usesFrozen = false
            if let versionID = occurrence.frozenVersionID,
               let version = versionsByID[versionID] {
                definition = version.definition
                usesFrozen = true
            } else {
                definition = definitionsByID[
                    occurrence.definitionID]
            }
            if occurrence.overridePhotoSet == true {
                definition?.photoFileName =
                    occurrence.overridePhotoFileName
            }
            guard let definition else { return nil }
            return TaskCardData(
                occurrence: occurrence,
                definition: definition,
                usesFrozenDefinition: usesFrozen)
        }
    }

    /// `generateOnInit: false` is for the background day-rollover
    /// order (apply pending actions, expire, save yesterday's
    /// record, then generate), where generating in init would run
    /// expiry/generation before the pending actions are applied.
    init(generateOnInit: Bool = true) {
        loadFromDatabase()
        // No photo pruning at launch or on save: orphaned
        // photos are left for お掃除確認.
        if generateOnInit, !StartupGuard.isProtected("tasks") {
            generateOccurrences()
        }
    }

    /// The scheduled occurrence for a definition on a scheduled
    /// day, creating it when it does not exist yet (a widget
    /// action on a future entry whose occurrence has not been
    /// generated). A manually created occurrence for the same
    /// day is a separate task and is never returned here.
    /// Returns nil when the definition is gone or deleted, or
    /// that day was deleted: a deleted definition generates
    /// nothing new, not even through a widget action.
    func ensureOccurrence(definitionID: UUID, scheduledDay: Date) -> UUID? {
        let day = Calendar.current.startOfDay(for: scheduledDay)
        if let existing = occurrences.first(where: {
            $0.definitionID == definitionID
                && !$0.manuallyCreated
                && Calendar.current.startOfDay(for: $0.scheduledDay) == day
        }) {
            return existing.status == .deleted ? nil : existing.id
        }
        guard definitions.contains(where: { $0.id == definitionID })
        else { return nil }
        let occurrence = TaskOccurrence(definitionID: definitionID,
                                        scheduledDay: day)
        occurrences.append(occurrence)
        save()
        return occurrence.id
    }

    var dayBoundary: DayBoundary { DayBoundary(minutes: dayBoundaryMinutes) }

    /// The current state as one value, for the shared
    /// state-based helpers below.
    private var currentState: State {
        State(tagKinds: tagKinds, definitions: definitions,
              deletedDefinitions: deletedDefinitions,
              occurrences: occurrences,
              versions: definitionVersions,
              templates: templates)
    }

    /// Adopts a state produced by a shared helper. Only the
    /// fields that helper can change are written back by the
    /// caller; this adopts all of them, which is the same
    /// state the helper started from plus its change.
    private func adopt(_ state: State) {
        // Assign only what actually changed: re-assigning an
        // equal @Published array still fires its observers,
        // and a foreground reload with no external change
        // would then re-run points / records / surfaces.
        if tagKinds != state.tagKinds { tagKinds = state.tagKinds }
        if definitions != state.definitions {
            definitions = state.definitions
        }
        if deletedDefinitions != state.deletedDefinitions {
            deletedDefinitions = state.deletedDefinitions
        }
        if occurrences != state.occurrences {
            occurrences = state.occurrences
        }
        if definitionVersions != state.versions {
            definitionVersions = state.versions
        }
        if templates != state.templates {
            templates = state.templates
        }
    }

    /// The definition an occurrence is shown with, for
    /// entrances outside this file (notifications, widget and
    /// Watch snapshots, records) that currently look the
    /// definition up in `definitions` only: a finished
    /// occurrence follows its frozen version and an
    /// occurrence left behind by a deleted definition is
    /// still found. Generation-style loops must keep using
    /// `definitions` (active only) so a deleted definition
    /// never schedules anything new.
    func displayDefinition(
        for occurrence: TaskOccurrence
    ) -> TaskDefinition? {
        currentState.displayDefinition(for: occurrence)
    }

    /// The card for one occurrence, shown with its frozen
    /// version when it has one.
    func card(for occurrence: TaskOccurrence) -> TaskCardData? {
        currentState.card(for: occurrence)
    }

    /// Display definition for every occurrence, keyed by
    /// occurrence ID. For entrances that judge occurrences
    /// in bulk; generation-style loops must keep using
    /// `definitions` (active only).
    func displayDefinitionsByOccurrenceID()
        -> [UUID: TaskDefinition] {
        currentState.displayDefinitionsByOccurrenceID()
    }

    /// Active and deleted definitions together, for origin
    /// lookups (a pending occurrence left behind by a
    /// deleted definition still belongs to its repeat).
    /// Never use this for generation or scheduling.
    var definitionsIncludingDeleted: [TaskDefinition] {
        definitions + deletedDefinitions
    }

    // MARK: Persistence

    private func loadFromDatabase() {
        dayBoundaryMinutes = DayBoundary.currentMinutes
        adopt(Self.loadState())
    }

    /// Saves the whole state, deleted definitions and frozen
    /// versions included, so an ordinary save can never drop
    /// a version an occurrence still references. Photo
    /// files are not pruned here.
    private func save() {
        let current = currentState
        let repaired = Self.repairedState(current)
        if repaired != current {
            adopt(repaired)
        }
        Self.saveRepairedState(repaired)
    }

    /// Photo files referenced by anything that must keep
    /// showing its photo: active and deleted definitions,
    /// frozen versions and templates.
    private var referencedPhotoFileNames: Set<String> {
        Set(definitions.compactMap(\.photoFileName))
            .union(deletedDefinitions.compactMap(\.photoFileName))
            .union(definitionVersions.compactMap {
                $0.definition.photoFileName
            })
            .union(occurrences.compactMap(
                \.overridePhotoFileName))
            .union(templates.compactMap(\.photoFileName))
    }

    /// Prunes photo files that are no longer referenced (used when
    /// an undo bar expires after a deletion). Referenced files,
    /// deleted-definition and frozen-version photos included,
    /// are always kept.
    func prunePhotoFilesNow() {
        // A row that cannot be read may still reference
        // a photo this decoded set cannot see. Keeping
        // every file is the safe side until it can be
        // read or explicitly replaced.
        guard CoreDatabase.unreadableDataRowCount() == 0
        else { return }
        TaskPhotoStore.pruneUnreferenced(
            referenced: referencedPhotoFileNames)
    }

    private nonisolated static func loadState() -> State {
        repairedState(State(CoreDatabase.loadTaskData()))
    }

    private nonisolated static func saveState(_ state: State) {
        saveRepairedState(repairedState(state))
    }

    private nonisolated static func saveRepairedState(
        _ state: State
    ) {
        CoreDatabase.saveTaskData(state.coreData)
    }

    /// Makes a state safe to store and to show, without
    /// dropping anything:
    ///
    /// - active and deleted definitions are disjoint (an ID
    ///   in both is the undo-restore shape; the active copy
    ///   wins and the stale deleted copy goes);
    /// - an occurrence whose definition row is missing
    ///   entirely (a broken import) gets that definition
    ///   back as a deleted definition, rebuilt from its
    ///   frozen version when there is one, so the occurrence
    ///   itself is never deleted to satisfy the database;
    /// - a finished occurrence, and a pending occurrence of
    ///   a deleted definition, without a frozen version is
    ///   frozen from the definition as it stands (the shape
    ///   older data and older backups arrive in);
    /// - a frozen version ID that points nowhere is frozen
    ///   again from the definition instead of failing the
    ///   whole save;
    /// - a frozen version no occurrence references is
    ///   dropped. That is the one automatic removal: it
    ///   can never be shown again, so it is not left for
    ///   the user to delete by hand. Every occurrence in
    ///   the state counts, whatever its status.
    private nonisolated static func repairedState(
        _ input: State
    ) -> State {
        var state = input

        var seenDefinitionIDs: Set<UUID> = []
        state.definitions = state.definitions.filter {
            seenDefinitionIDs.insert($0.id).inserted
        }
        for index in state.definitions.indices {
            state.definitions[index].deletedAt = nil
        }
        let activeIDs = Set(state.definitions.map(\.id))
        var seenDeletedIDs: Set<UUID> = []
        state.deletedDefinitions = state.deletedDefinitions.filter {
            !activeIDs.contains($0.id)
                && seenDeletedIDs.insert($0.id).inserted
        }
        for index in state.deletedDefinitions.indices
        where state.deletedDefinitions[index].deletedAt == nil {
            state.deletedDefinitions[index].deletedAt = Date()
        }

        var seenVersionIDs: Set<UUID> = []
        state.versions = state.versions.filter {
            seenVersionIDs.insert($0.id).inserted
        }
        for index in state.versions.indices {
            // The frozen tag names are the snapshot; the
            // definition inside the version shows those
            // names even if a later rename touched the
            // copy, and deletion time is state, not
            // version content.
            state.versions[index].definition.tags =
                state.versions[index].tagNames
            state.versions[index].definition.id =
                state.versions[index].definitionID
            state.versions[index].definition.deletedAt = nil
        }

        // Rebuild a missing definition row as deleted, from
        // the frozen version that still carries its content
        // when there is one.
        let knownIDs = Set(state.allDefinitions.map(\.id))
        var rebuiltIDs: Set<UUID> = []
        for occurrence in state.occurrences
        where !knownIDs.contains(occurrence.definitionID)
            && rebuiltIDs.insert(occurrence.definitionID).inserted {
            if let version = state.versions.first(where: {
                $0.definitionID == occurrence.definitionID
            }) {
                var definition = version.definition
                definition.deletedAt = Date()
                state.deletedDefinitions.append(definition)
            } else {
                state.deletedDefinitions.append(TaskDefinition(
                    id: occurrence.definitionID,
                    tags: occurrence.overrideTags ?? [],
                    text: occurrence.overrideText ?? "",
                    repeatKind: .once,
                    startDay: occurrence.scheduledDay,
                    isEnabled: false,
                    createdAt: occurrence.scheduledDay,
                    deletedAt: Date()))
            }
        }

        let versionIDs = Set(state.versions.map(\.id))
        for index in state.occurrences.indices {
            let occurrence = state.occurrences[index]
            let frozenIsValid = occurrence.frozenVersionID.map {
                versionIDs.contains($0)
            } ?? false
            let needsFreeze = !frozenIsValid
                && (occurrence.status != .pending
                    || state.isDeletedDefinition(
                        id: occurrence.definitionID))
            if needsFreeze,
               let definition = state.definition(
                   id: occurrence.definitionID) {
                state.occurrences[index].frozenVersionID =
                    freezeVersionID(for: definition, in: &state)
            } else if occurrence.frozenVersionID != nil,
                      !frozenIsValid {
                // A pending occurrence of a live definition
                // follows the latest definition; a dangling
                // version ID must not fail the save.
                state.occurrences[index].frozenVersionID = nil
            }
        }
        let referencedVersionIDs = Set(
            state.occurrences.compactMap(\.frozenVersionID))
        let droppedPhotoNames = Set(
            state.versions
                .filter {
                    !referencedVersionIDs.contains($0.id)
                }
                .compactMap(\.definition.photoFileName))
        state.versions = state.versions.filter {
            referencedVersionIDs.contains($0.id)
        }
        if !droppedPhotoNames.isEmpty {
            // The version goes automatically, its photo does
            // not: keep the file for お掃除確認 instead of
            // letting the undo-expiry photo prune take it.
            TaskPhotoStore.protect(
                fileNames: droppedPhotoNames)
        }
        return state
    }

    /// The version ID for `definition` as it stands now,
    /// reusing an identical existing version (same definition,
    /// every field including the repeat conditions and the
    /// tag name; only deletion time is not content) instead
    /// of storing the same snapshot twice.
    @discardableResult
    private nonisolated static func freezeVersionID(
        for definition: TaskDefinition,
        in state: inout State
    ) -> UUID {
        var content = definition
        content.deletedAt = nil
        if let existing = state.versions.first(where: {
            guard $0.definitionID == content.id,
                  TaskTags.sameCombination(
                      $0.tagNames, content.tags)
            else { return false }
            var comparable = content
            comparable.tags = $0.definition.tags
            return $0.definition == comparable
        }) {
            return existing.id
        }
        let version = TaskDefinitionVersion(definition: content)
        state.versions.append(version)
        return version.id
    }

    /// Freezes one occurrence at the definition it is
    /// currently shown with, when it ends. An occurrence
    /// already frozen (left behind by a deleted definition,
    /// or revived from one) keeps its version: ending it
    /// again must not move it to a newer definition.
    private nonisolated static func freezeOccurrence(
        at index: Int, in state: inout State
    ) {
        guard state.occurrences[index].frozenVersionID == nil,
              let definition = state.definition(
                  id: state.occurrences[index].definitionID)
        else { return }
        state.occurrences[index].frozenVersionID =
            freezeVersionID(for: definition, in: &state)
    }

    /// Re-reads the database (e.g. after a notification action
    /// changed an occurrence while the app was in the
    /// background), then generates any occurrences that have
    /// become due. The name is kept for existing callers.
    /// Returns true when generation expired a started
    /// occurrence, so the caller can stop the Pomodoro
    /// without generating a second time.
    @discardableResult
    func reloadFromDefaults() -> Bool {
        loadFromDatabase()
        return generateOccurrences()
    }

    /// Restores a snapshot taken before an undoable action.
    /// The snapshot shape predates deleted definitions and
    /// frozen versions, so those are reconciled instead of
    /// dropped: a definition the snapshot has as active is
    /// active again (undoing its deletion), and occurrences
    /// in the snapshot keep pointing at versions that are
    /// all still here. No caller uses this shape today.
    func restoreSnapshot(tagKinds: [String: TagKind],
                         definitions: [TaskDefinition],
                         occurrences: [TaskOccurrence],
                         templates: [TaskTemplate]) {
        let restoredIDs = Set(definitions.map(\.id))
        adopt(State(
            tagKinds: tagKinds,
            definitions: definitions,
            deletedDefinitions: deletedDefinitions.filter {
                !restoredIDs.contains($0.id)
            },
            occurrences: occurrences,
            versions: definitionVersions,
            templates: templates))
        save()
    }

    /// Full snapshot restore including deleted definitions
    /// and frozen versions, for callers that capture them.
    /// Undo uses this too: a version the undone action
    /// froze is referenced by no restored occurrence, so
    /// the common save repair and normalizer drop it
    /// instead of leaving it behind.
    func restoreSnapshot(tagKinds: [String: TagKind],
                         definitions: [TaskDefinition],
                         deletedDefinitions: [TaskDefinition],
                         occurrences: [TaskOccurrence],
                         definitionVersions: [TaskDefinitionVersion],
                         templates: [TaskTemplate]) {
        adopt(State(
            tagKinds: tagKinds,
            definitions: definitions,
            deletedDefinitions: deletedDefinitions,
            occurrences: occurrences,
            versions: definitionVersions,
            templates: templates))
        save()
    }

    func setDayBoundaryMinutes(_ minutes: Int) {
        dayBoundaryMinutes = DayBoundary.normalised(minutes)
        AppSettings.set(.int(dayBoundaryMinutes),
                        for: .dayBoundaryMinutes)
        generateOccurrences()
    }

    /// The one completion recording for every entrance
    /// (list, widget, Watch, Live Activity, notification,
    /// shortcut, pause): the actual start and end stay
    /// registered after finishing. Started before finishing
    /// keeps that start, registers `date` as the end and
    /// its duration; finished without starting registers
    /// `date` as both start and end and zero seconds as
    /// the duration, leaving the definition's previous
    /// measured duration untouched. Freezes the definition
    /// version first, exactly as the in-app actions do.
    private nonisolated static func recordCompletionInState(
        _ state: inout State, at index: Int, date rawDate: Date,
        paused: Bool = false,
        boundary: DayBoundary = .current
    ) {
        let date = dateWithSecondsZeroed(rawDate)
        if let startedAt = optionalDateWithSecondsZeroed(
                state.occurrences[index].startedAt),
           date >= startedAt {
            let actual = Int(date.timeIntervalSince(startedAt))
            state.occurrences[index].actualStartedAt = startedAt
            state.occurrences[index].actualSeconds = actual
            if let definitionIndex = state.definitions.firstIndex(
                where: {
                    $0.id == state.occurrences[index].definitionID
                }) {
                state.definitions[definitionIndex]
                    .lastActualSeconds = actual
            }
        } else {
            state.occurrences[index].actualStartedAt = date
            state.occurrences[index].actualSeconds = 0
        }
        freezeOccurrence(at: index, in: &state)
        state.occurrences[index].status = .completed
        if paused {
            state.occurrences[index].pausedCompletion = true
        }
        state.occurrences[index].completedAt = date
        state.occurrences[index].finishedLogicalDay =
            boundary.operationLogicalDay(at: date)
        state.occurrences[index].skippedAt = nil
        state.occurrences[index].startedAt = nil
    }

    /// Settles a completion into the done history on its
    /// operation day, without touching the occurrence
    /// itself. Used when the occurrence cannot be
    /// completed now because a later operation already
    /// moved it on (started / completed / skipped today):
    /// yesterday's 済み still counts for yesterday, and
    /// today's state stays as it is. A later operation on
    /// the same logical day is that day's final word, so
    /// nothing is settled then; an occurrence already
    /// completed on the operation day is already settled.
    /// Returns whether the completion stands settled for
    /// its operation day (recorded now, or already recorded
    /// by the completion on that day).
    @discardableResult
    private nonisolated static func settleCompletionHistory(
        state: State, at index: Int, date: Date,
        boundary: DayBoundary
    ) -> Bool {
        let occurrence = state.occurrences[index]
        guard occurrence.status != .deleted,
              !occurrence.hasOperationAfter(
                  date, onSameLogicalDay: boundary)
        else { return false }
        if occurrence.status == .completed {
            let finishedDay = occurrence.finishedLogicalDay
                ?? occurrence.completedAt.map {
                    boundary.operationLogicalDay(at: $0)
                }
            if let finishedDay,
               Calendar.current.isDate(
                   finishedDay,
                   inSameDayAs: boundary.operationLogicalDay(
                       at: date)) {
                return true
            }
        }
        guard let definition = state.displayDefinition(
            for: occurrence) else { return false }
        DoneHistoryStore.record(
            kind: .task, sourceID: occurrence.id,
            name: EffectiveTaskValues(
                definition: definition,
                occurrence: occurrence).text,
            at: date,
            logicalDay: boundary.operationLogicalDay(at: date))
        return true
    }

    /// Settles an old start / また今度 into the done
    /// history on its operation day, without touching the
    /// occurrence itself: that day's completion entry is
    /// removed when it does not postdate the operation,
    /// and no other day's entry is touched. A later
    /// operation on the same logical day is that day's
    /// final word, so nothing is settled then.
    private nonisolated static func settleRemovalHistory(
        occurrence: TaskOccurrence, date: Date,
        boundary: DayBoundary
    ) {
        guard occurrence.status != .deleted,
              !occurrence.hasOperationAfter(
                  date, onSameLogicalDay: boundary)
        else { return }
        DoneHistoryStore.remove(
            kind: .task, sourceID: occurrence.id,
            logicalDay: boundary.operationLogicalDay(at: date),
            completedAtOrBefore: date)
    }

    /// Applies a notification action directly to the stored state, without
    /// needing a live store. `action` is "start", "pause", "complete" or "skip".
    /// Ending an occurrence freezes its definition version here
    /// exactly as the in-app actions do, through the same state.
    nonisolated static func applyNotificationAction(occurrenceID: UUID, action: String, at rawDate: Date = Date()) -> Bool {
        let date = dateWithSecondsZeroed(rawDate)
        var state = loadState()
        guard let index = state.occurrences.firstIndex(where: { $0.id == occurrenceID }),
              state.occurrences[index].status != .deleted else {
            return false
        }
        // No live store here, so the stored day boundary
        // is the judgement, as before.
        let boundary = DayBoundary.current
        switch action.lowercased() {
        case "pause":
            guard state.occurrences[index].status == .pending,
                  state.occurrences[index].startedAt != nil else { return false }
            let paused = pauseInState(&state, occurrenceID: occurrenceID, at: date)
            if paused { saveState(state) }
            return paused
        case "start":
            // A later start / completion / skip already
            // moved this occurrence on: settle the old
            // start on its operation day only.
            guard state.occurrences[index].status == .pending,
                  !state.occurrences[index]
                      .hasOperationAfter(date)
            else {
                settleRemovalHistory(
                    occurrence: state.occurrences[index],
                    date: date, boundary: boundary)
                return false
            }
            if let existing = state.occurrences[index].startedAt, existing <= date {
                return true
            }
            state.occurrences[index].applyStart(at: date)
        case "complete", "completed", "done":
            guard state.occurrences[index].status == .pending,
                  !state.occurrences[index]
                      .hasOperationAfter(date)
            else {
                return settleCompletionHistory(
                    state: state, at: index, date: date,
                    boundary: boundary)
            }
            recordCompletionInState(&state, at: index, date: date)
            if let definition = state.displayDefinition(
                for: state.occurrences[index]) {
                DoneHistoryStore.record(
                    kind: .task, sourceID: occurrenceID,
                    name: EffectiveTaskValues(
                        definition: definition,
                        occurrence: state.occurrences[index]).text,
                    at: date,
                    logicalDay: boundary.operationLogicalDay(
                        at: date))
            }
        case "skip", "skipped":
            guard state.occurrences[index].status == .pending,
                  !state.occurrences[index]
                      .hasOperationAfter(date)
            else {
                settleRemovalHistory(
                    occurrence: state.occurrences[index],
                    date: date, boundary: boundary)
                return false
            }
            // A dateless or one-off task is only out
            // of today's targets, like the in-app
            // skip: it stays pending and returns
            // tomorrow. A repeat occurrence ends.
            if let definition = state.displayDefinition(
                for: state.occurrences[index]),
               state.occurrences[index]
                   .staysPendingWhenSkipped(
                       definition: definition) {
                state.occurrences[index].skippedAt = date
                state.occurrences[index].startedAt = nil
                state.occurrences[index].actualStartedAt = nil
                state.occurrences[index].actualSeconds = nil
                settleRemovalHistory(
                    occurrence: state.occurrences[index],
                    date: date, boundary: boundary)
                break
            }
            freezeOccurrence(at: index, in: &state)
            state.occurrences[index].status = .skipped
            state.occurrences[index].skippedAt = date
            state.occurrences[index].finishedLogicalDay =
                boundary.operationLogicalDay(at: date)
            state.occurrences[index].completedAt = nil
            state.occurrences[index].startedAt = nil
            state.occurrences[index].actualStartedAt = nil
            state.occurrences[index].actualSeconds = nil
            settleRemovalHistory(
                occurrence: state.occurrences[index],
                date: date, boundary: boundary)
        default:
            return false
        }
        saveState(state)
        return true
    }

    enum ShortcutTaskAddResult: Equatable {
        case added(tag: String)
        case notAllowed
    }

    /// Task tags in category order, from the stored categories and
    /// tag kinds. Used to resolve parameter-specified tags: only
    /// ones that exist here as task tags are attached.
    private nonisolated static func storedTaskTags(state: State? = nil) -> [String] {
        // Categories live in SQLite now; the link data is the
        // same list the screens show, deleted tags excluded.
        let categories = CoreDatabase.loadLinkData().categories
        let kinds = (state ?? loadState()).tagKinds
        return categories.filter { kinds[$0] == .task }
    }

    /// Adds a task from parameters directly to the stored state, so
    /// a Shortcut / Siri intent works while the app is not running.
    /// This is the same addition as manual entry with the fields
    /// filled in from the parameters: no duplicate check, so
    /// running it again adds another copy. When none was
    /// specified, the task default tags apply; no tag is
    /// created for them.
    nonisolated static func addTaskFromParameters(
        _ parameters: TaskAddParameters, at date: Date = Date()
    ) -> ShortcutTaskAddResult? {
        let text = parameters.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var state = loadState()
        let definition = parameters.makeDefinition(
            taskTagsInOrder: storedTaskTags(state: state), now: date)
        state.definitions.append(definition)
        for name in definition.tags {
            state.tagKinds[name] = .task
        }
        _ = generateInState(&state, boundary: DayBoundary.current, now: date)
        saveState(state)
        return .added(tag: definition.tag)
    }

    /// Builds the definition a parameter add would create, without
    /// saving it, for the confirmation screen.
    nonisolated static func draftDefinition(
        from parameters: TaskAddParameters, at date: Date = Date()
    ) -> TaskDefinition? {
        let text = parameters.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let state = loadState()
        return parameters.makeDefinition(
            taskTagsInOrder: storedTaskTags(state: state), now: date)
    }
    // MARK: Backup

    func exportBackup() -> TaskBackup {
        // Photo files themselves are not in the definition, so the
        // compressed image data travels with the backup keyed by
        // definition ID. Deleted definitions and frozen
        // versions travel in `exportDefinitionArchiveBackup()`,
        // which the backup format embeds next to this.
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
        // Combinations travel in tag-list order, so the
        // single `tag` an older version reads from this
        // backup is the topmost tag of each combination.
        let tagOrder = CoreDatabase.loadLinkData().categories
        func ordered(_ definition: TaskDefinition)
            -> TaskDefinition {
            var copy = definition
            copy.tags = TaskTags.ordered(
                definition.tags, by: tagOrder)
            return copy
        }
        return TaskBackup(
            tagKinds: tagKinds,
            definitions: definitions.map(ordered),
            occurrences: occurrences.map { occurrence in
                var copy = occurrence
                if let override = copy.overrideTags {
                    copy.overrideTags = TaskTags.ordered(
                        override, by: tagOrder)
                }
                return copy
            },
            photoDataByDefinitionID: photoData.isEmpty ? nil : photoData,
            templates: templates.isEmpty ? nil : templates.map {
                var copy = $0
                copy.tags = TaskTags.ordered(
                    $0.tags, by: tagOrder)
                return copy
            },
            templatePhotoDataByTemplateID: templatePhotoData.isEmpty ? nil : templatePhotoData,
            definitionArchive: exportDefinitionArchiveBackup()
        )
    }

    /// Deleted definitions, frozen versions and the photo
    /// data they reference, for the backup format to embed
    /// next to `exportBackup()`. Without this, a restore
    /// would lose every past occurrence's frozen definition
    /// and every occurrence a deleted definition left behind.
    func exportDefinitionArchiveBackup()
        -> TaskDefinitionArchiveBackup {
        var photoData: [String: Data] = [:]
        let fileNames = Set(
            deletedDefinitions.compactMap(\.photoFileName))
            .union(definitionVersions.compactMap {
                $0.definition.photoFileName
            })
            .union(occurrences.compactMap(
                \.overridePhotoFileName))
        for fileName in fileNames {
            if let data = TaskPhotoStore.loadData(
                fileName: fileName) {
                photoData[fileName] = data
            }
        }
        let tagOrder = CoreDatabase.loadLinkData().categories
        return TaskDefinitionArchiveBackup(
            deletedDefinitions: deletedDefinitions.map {
                var copy = $0
                copy.tags = TaskTags.ordered(
                    $0.tags, by: tagOrder)
                return copy
            },
            versions: definitionVersions.map {
                var copy = $0
                copy.tagNames = TaskTags.ordered(
                    $0.tagNames, by: tagOrder)
                copy.definition.tags = copy.tagNames
                return copy
            },
            photoDataByFileName: photoData.isEmpty
                ? nil : photoData)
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
    /// current one (日替わり時刻 aside: it is a behaviour
    /// setting). Returns the definition ID map used (identity
    /// in replace mode).
    ///
    /// `archive` carries the deleted definitions and frozen
    /// versions from the same backup and must be passed in the
    /// same call: importing the occurrences first and the
    /// archive afterwards would leave their frozen version IDs
    /// dangling in between. A nil archive is an older backup:
    /// replace mode then has no deleted definitions or
    /// versions (finished occurrences freeze from their
    /// definition on save, as they did before versions
    /// existed), and add mode keeps the current ones.
    @discardableResult
    func importBackup(_ backup: TaskBackup,
                      archive: TaskDefinitionArchiveBackup?,
                      replace: Bool) -> [UUID: UUID] {
        // The archive embedded in the backup itself is used
        // when the caller did not pass one separately.
        let archive = archive ?? backup.definitionArchive
        // A definition carrying a deletion time is a deleted
        // definition wherever the backup put it.
        let activeImported = backup.definitions.filter {
            $0.deletedAt == nil
        }
        let deletedImported = backup.definitions.filter {
            $0.deletedAt != nil
        } + (archive?.deletedDefinitions ?? [])
        let versionsImported = archive?.versions ?? []

        // Archive photos are keyed by file name; each file is
        // written once under a fresh name, however many
        // deleted definitions / versions share it.
        var archivePhotoNames: [String: String] = [:]
        func archivePhotoName(
            for fileName: String?
        ) -> String? {
            guard let fileName,
                  let data = archive?.photoDataByFileName?[
                      fileName]
            else { return nil }
            if let existing = archivePhotoNames[fileName] {
                return existing
            }
            guard let saved = TaskPhotoStore.save(data: data)
            else { return nil }
            archivePhotoNames[fileName] = saved
            return saved
        }

        var definitionIDMap: [UUID: UUID] = [:]
        var versionIDMap: [UUID: UUID] = [:]
        // Ordinary saves preserve deleted definitions and
        // versions they do not mention, so a replace import
        // removes the ones the backup does not carry
        // explicitly below; otherwise they would come back
        // on the next load.
        let existingTaskData = replace
            ? CoreDatabase.loadTaskData() : CoreTaskData()
        let existingDeletedIDs = Set(
            existingTaskData.deletedDefinitions.map(\.id))
        let existingVersionIDs = Set(
            existingTaskData.versions.map(\.id))
        if replace {
            for definition in activeImported + deletedImported {
                definitionIDMap[definition.id] = definition.id
            }
            for version in versionsImported {
                versionIDMap[version.id] = version.id
            }
            tagKinds = backup.tagKinds
            definitions = activeImported.map { definition in
                var copy = definition
                copy.photoFileName = importedPhotoFileName(for: definition, in: backup)
                return copy
            }
            deletedDefinitions = deletedImported.map { definition in
                var copy = definition
                copy.photoFileName = archivePhotoName(
                    for: definition.photoFileName)
                    ?? importedPhotoFileName(
                        for: definition, in: backup)
                return copy
            }
            definitionVersions = versionsImported.map { version in
                var copy = version
                copy.definition.photoFileName = archivePhotoName(
                    for: version.definition.photoFileName)
                return copy
            }
            occurrences = backup.occurrences.map { occurrence in
                var copy = occurrence
                if copy.overridePhotoSet == true {
                    copy.overridePhotoFileName =
                        archivePhotoName(
                            for: copy.overridePhotoFileName)
                }
                return copy
            }
            // Old backups carry no templates, so a replace import of
            // one leaves no templates, like its definitions.
            templates = (backup.templates ?? []).map { template in
                var copy = template
                copy.photoFileName = importedPhotoFileName(for: template, in: backup)
                return copy
            }
            for template in templates {
                for name in template.tags {
                    tagKinds[name] = .task
                }
            }
            for definition in deletedDefinitions {
                for name in definition.tags {
                    tagKinds[name] = .task
                }
            }
            // 日替わり時刻 is a behaviour setting, not part
            // of the tasks: replacing tasks alone never
            // changes it. Restore applies it with the
            // appearance / behaviour settings.
        } else {
            for definition in activeImported + deletedImported {
                definitionIDMap[definition.id] = UUID()
            }
            for version in versionsImported {
                versionIDMap[version.id] = UUID()
            }
            func remapped(
                _ definition: TaskDefinition
            ) -> TaskDefinition {
                var copy = definition
                copy.id = definitionIDMap[definition.id]
                    ?? UUID()
                copy.originDefinitionID =
                    definition.originDefinitionID.map {
                        definitionIDMap[$0] ?? $0
                    }
                return copy
            }
            for definition in activeImported {
                var copy = remapped(definition)
                copy.photoFileName = importedPhotoFileName(for: definition, in: backup)
                definitions.append(copy)
                for name in copy.tags {
                    tagKinds[name] = .task
                }
            }
            for definition in deletedImported {
                var copy = remapped(definition)
                copy.photoFileName = archivePhotoName(
                    for: definition.photoFileName)
                    ?? importedPhotoFileName(
                        for: definition, in: backup)
                deletedDefinitions.append(copy)
                for name in copy.tags {
                    tagKinds[name] = .task
                }
            }
            for version in versionsImported {
                var copy = version
                copy.id = versionIDMap[version.id] ?? UUID()
                copy.definitionID = definitionIDMap[
                    version.definitionID] ?? version.definitionID
                copy.definition = remapped(version.definition)
                copy.definition.id = copy.definitionID
                copy.definition.deletedAt = nil
                copy.definition.photoFileName =
                    archivePhotoName(
                        for: version.definition.photoFileName)
                definitionVersions.append(copy)
            }
            for occurrence in backup.occurrences {
                guard let definitionID = definitionIDMap[occurrence.definitionID] else { continue }
                var copy = occurrence
                copy.id = UUID()
                copy.definitionID = definitionID
                // A frozen version from the same backup
                // follows its remapped copy; one the backup
                // does not carry is left for the save repair
                // to freeze from the imported definition.
                if let frozen = occurrence.frozenVersionID {
                    copy.frozenVersionID = versionIDMap[frozen]
                }
                if copy.overridePhotoSet == true {
                    copy.overridePhotoFileName =
                        archivePhotoName(
                            for: copy.overridePhotoFileName)
                }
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
                for name in copy.tags {
                    tagKinds[name] = .task
                }
            }
        }
        save()
        if replace {
            let deletedToRemove = existingDeletedIDs
                .subtracting(deletedDefinitions.map(\.id))
                .subtracting(definitions.map(\.id))
            if !deletedToRemove.isEmpty {
                CoreDatabase.deleteDeletedTaskDefinitions(
                    ids: deletedToRemove)
            }
            let versionsToRemove = existingVersionIDs
                .subtracting(definitionVersions.map(\.id))
            if !versionsToRemove.isEmpty {
                // Refuses any version an occurrence still
                // references, so a version the imported
                // occurrences need is never removed here.
                CoreDatabase.deleteUnusedTaskVersions(
                    ids: versionsToRemove)
            }
        }
        generateOccurrences()
        return definitionIDMap
    }

    /// Older call shape without the archive; see the
    /// archive-taking form above.
    @discardableResult
    func importBackup(_ backup: TaskBackup,
                      replace: Bool) -> [UUID: UUID] {
        importBackup(backup, archive: nil, replace: replace)
    }

    /// Adds checked entries from a generic task import file
    /// (TaskImportFeature). Append only, like the add mode of
    /// `importBackup`: existing definitions, occurrences and
    /// templates are untouched, and every imported entry keeps
    /// the fresh ID it was converted with, so importing the
    /// same file again adds another copy (the preview is where
    /// duplicates are avoided, by turning entries off).
    func addImportedItems(_ items: [TaskImportItem]) {
        for item in items {
            if let definition = item.definition {
                var definition = definition
                definition.deletedAt = nil
                definitions.append(definition)
                for name in definition.tags {
                    tagKinds[name] = .task
                }
            }
            if let template = item.template {
                templates.append(template)
                for name in template.tags {
                    tagKinds[name] = .task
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

    /// Renames a tag. Definitions, deleted definitions and
    /// templates follow the new name. A pending occurrence
    /// whose tag was changed for this occurrence only keeps
    /// that tag as it is. Finished occurrences keep the old
    /// name unless `includeFinished` (the user chose
    /// 「過去分も直す」); rewriting them uses this
    /// occurrence's override only, so a frozen version
    /// shared with other occurrences is never mutated.
    /// Pending occurrences left behind by a deleted
    /// definition are unfinished, so they follow the rename
    /// through their override the same way.
    func renameTag(_ old: String, to new: String,
                   includeFinished: Bool = false) {
        let newName = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, old != newName else { return }
        if isTaskTag(old) || isTaskTag(newName) {
            tagKinds[newName] = .task
        }
        tagKinds.removeValue(forKey: old)
        // Only that one tag in each combination takes
        // the new name; the rest stay, and merging into
        // a tag already present leaves it once.
        for index in definitions.indices {
            definitions[index].tags = TaskTags.replacing(
                old, with: newName,
                in: definitions[index].tags)
        }
        for index in deletedDefinitions.indices {
            deletedDefinitions[index].tags = TaskTags.replacing(
                old, with: newName,
                in: deletedDefinitions[index].tags)
        }
        for index in templates.indices {
            templates[index].tags = TaskTags.replacing(
                old, with: newName,
                in: templates[index].tags)
        }
        let state = currentState
        for index in occurrences.indices {
            let occurrence = occurrences[index]
            guard let shown = state.displayDefinition(for: occurrence)
            else { continue }
            let effectiveTags = occurrence.overrideTags
                ?? shown.tags
            guard effectiveTags.contains(old) else { continue }
            let isFinished = occurrence.status == .completed
                || occurrence.status == .skipped
                || occurrence.status == .expired
            if isFinished {
                guard includeFinished else { continue }
            } else if occurrence.status == .pending {
                // Following the latest definition: the
                // definition rename above already moves it,
                // unless this occurrence alone was changed
                // to the old tag, which stays as it is.
                guard state.usesFrozenDefinition(occurrence)
                else { continue }
            } else {
                continue
            }
            let renamed = TaskTags.replacing(
                old, with: newName, in: effectiveTags)
            occurrences[index].overrideTags =
                TaskTags.sameCombination(renamed, shown.tags)
                    ? nil : renamed
        }
        save()
    }

    /// 「過去分も新しいタグへ直す」 for one repeat whose
    /// tag combination changed: finished occurrences of
    /// this definition that showed the old combination
    /// now show the new one, via their own override
    /// only. Occurrences changed to a different
    /// combination for that occurrence only are
    /// untouched.
    func rewriteFinishedTags(definitionID: UUID,
                             from old: [String],
                             to new: [String]) {
        let oldTags = TaskTags.normalized(old)
        let newTags = TaskTags.normalized(new)
        guard !TaskTags.sameCombination(oldTags, newTags)
        else { return }
        let state = currentState
        var changed = false
        for index in occurrences.indices
        where occurrences[index].definitionID == definitionID {
            let occurrence = occurrences[index]
            guard occurrence.status == .completed
                    || occurrence.status == .skipped
                    || occurrence.status == .expired,
                  let shown = state.displayDefinition(for: occurrence),
                  TaskTags.sameCombination(
                      occurrence.overrideTags ?? shown.tags,
                      oldTags)
            else { continue }
            occurrences[index].overrideTags =
                TaskTags.sameCombination(newTags, shown.tags)
                    ? nil : newTags
            changed = true
        }
        if changed { save() }
    }

    /// A tag being deleted never deletes its tasks: active
    /// definitions keep the tag name, pending occurrences
    /// keep showing under it, and past occurrences keep
    /// their frozen tag name. The tag row itself (and with
    /// it the tag bar entry) is deleted on the link-store /
    /// database side, where its row keeps the kind so
    /// recreating the same name revives the same task tag.
    /// Nothing in
    /// the task state changes, so there is nothing to save
    /// (saving here could also revive the tag row before
    /// the link store has marked it deleted).
    func deleteTag(_ tag: String) {
        _ = tag
    }

    // MARK: Definitions

    func upsertDefinition(_ definition: TaskDefinition) {
        // A deleted definition is never resurrected by an
        // edit: its occurrences stay on the version frozen
        // at deletion time, and only new generation stopped.
        // (An editor opened from a frozen card must not be
        // offered at all; this is the data-side guard.)
        guard !deletedDefinitions.contains(where: {
            $0.id == definition.id
        }) else { return }
        var definition = definition
        definition.deletedAt = nil
        definition.tags = TaskTags.normalized(definition.tags)
        definition.text = definition.text.trimmingCharacters(in: .whitespacesAndNewlines)
        definition.startDay = Calendar.current.startOfDay(for: definition.startDay)
        definition.endDay = definition.endDay.map { Calendar.current.startOfDay(for: $0) }
        definition.weekdays = Array(Set(definition.weekdays.filter { (1...7).contains($0) })).sorted()
        definition.monthDay = min(max(definition.monthDay, 1), 31)
        definition.intervalValue = max(definition.intervalValue, 1)
        definition.yearMonth = definition.yearMonth.map { min(max($0, 1), 12) }
        definition.repeatStyleID =
            normalizedRepeatStyleID(definition.repeatStyleID)
        definition.hour = min(max(definition.hour, 0), 23)
        definition.minute = min(max(definition.minute, 0), 59)
        definition.deadlineHour = definition.deadlineHour.map { min(max($0, 0), 23) }
        definition.deadlineMinute = definition.deadlineMinute.map { min(max($0, 0), 59) }
        if definition.deadlineKind == .none { definition.autoExpire = false }
        definition.estimateMinutes = definition.estimateMinutes.map { min(max($0, 0), 1440) }
        if let index = definitions.firstIndex(where: { $0.id == definition.id }) {
            let old = definitions[index]
            if old.repeatKind != definition.repeatKind
                || old.weekdays != definition.weekdays
                || old.monthDay != definition.monthDay
                || old.intervalValue != definition.intervalValue
                || old.yearMonth != definition.yearMonth
                || old.normalDayShift != definition.normalDayShift
                || old.repeatStyleID != definition.repeatStyleID
                || old.startDay != definition.startDay
                || old.hasScheduledDateValue
                    != definition.hasScheduledDateValue
                || old.endDay != definition.endDay {
                definition.skippedScheduledDays = nil
            }
            // Clearing a repeat's future start date means the
            // schedule is no longer held back: count from
            // today instead of waiting for the old start.
            // A past anchor stays, keeping interval parity
            // and never backfilling.
            if definition.repeatKind != .once,
               old.hasScheduledDateValue,
               !definition.hasScheduledDateValue {
                let logicalToday = dayBoundary.logicalDate(for: Date())
                if definition.startDay > logicalToday {
                    definition.startDay = logicalToday
                }
            }
            definitions[index] = definition
        } else {
            definitions.append(definition)
        }
        for name in definition.tags {
            tagKinds[name] = .task
        }
        // A one-off task is one independent occurrence; its
        // definition date and the occurrence date are the same
        // thing, so editing either side moves the one task
        // instead of leaving an old occurrence behind and
        // generating a second one for the new date.
        if definition.repeatKind == .once,
           let index = occurrences.firstIndex(where: {
               $0.definitionID == definition.id
                   && $0.status == .pending
                   && $0.frozenVersionID == nil
           }) {
            if definition.isDatelessOneOff {
                // Clearing the date keeps the occurrence as
                // it is (started / paused state included);
                // only its date presence follows.
                occurrences[index].overrideHasScheduledDate = nil
                occurrences[index].postponedToDay = nil
                occurrences[index].actualCalendarDay = nil
            } else {
                occurrences[index].overrideHasScheduledDate = nil
                // The definition date is the actual calendar
                // date; the occurrence belongs to the logical
                // day that date plus its start time falls in.
                let logicalDay = dayBoundary.logicalDay(
                    calendarDay: definition.startDay,
                    hasStartTime: definition.hasStartTimeValue,
                    hour: definition.hour, minute: definition.minute)
                if occurrences[index].effectiveDay != logicalDay {
                    occurrences[index].scheduledDay = logicalDay
                    occurrences[index].postponedToDay = nil
                    occurrences[index].startedAt = nil
                    occurrences[index].actualSeconds = nil
                }
            }
        }
        save()
        generateOccurrences()
    }

    func deleteDefinition(_ definition: TaskDefinition) {
        deleteDefinition(id: definition.id)
    }

    /// Deletes a definition without deleting any of its
    /// occurrences: past, today, pending and future
    /// occurrences all stay and only new generation stops.
    /// Occurrences not frozen yet freeze at the definition
    /// as it stands now (plus each occurrence's own
    /// overrides); ones already finished keep the version
    /// from when they finished. The definition row itself
    /// is kept as deleted, with its photo reference.
    func deleteDefinition(id: UUID) {
        guard let index = definitions.firstIndex(
            where: { $0.id == id }) else { return }
        var state = currentState
        let definition = state.definitions[index]
        // Freeze only when an occurrence actually needs the
        // version: deleting a definition with no occurrences,
        // or one whose occurrences are all frozen already,
        // must not leave a version nothing references. An
        // occurrence pointing at a version that no longer
        // exists counts as needing one, matching the repair
        // the save below would otherwise do on its own.
        let existingVersionIDs = Set(state.versions.map(\.id))
        let needsVersion = state.occurrences.contains {
            $0.definitionID == id
                && !($0.frozenVersionID.map {
                    existingVersionIDs.contains($0)
                } ?? false)
        }
        if needsVersion {
            let versionID = Self.freezeVersionID(
                for: definition, in: &state)
            for occurrenceIndex in state.occurrences.indices
            where state.occurrences[occurrenceIndex]
                    .definitionID == id
                && !(state.occurrences[occurrenceIndex]
                    .frozenVersionID.map {
                        existingVersionIDs.contains($0)
                    } ?? false) {
                state.occurrences[occurrenceIndex]
                    .frozenVersionID = versionID
            }
        }
        var deleted = definition
        deleted.deletedAt = Date()
        state.definitions.remove(at: index)
        state.deletedDefinitions.append(deleted)
        adopt(state)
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
        template.tags = TaskTags.normalized(template.tags)
        template.text = template.text.trimmingCharacters(in: .whitespacesAndNewlines)
        template.weekdays = Array(Set(template.weekdays.filter { (1...7).contains($0) })).sorted()
        template.monthDay = min(max(template.monthDay, 1), 31)
        template.intervalValue = max(template.intervalValue, 1)
        template.yearMonth = template.yearMonth.map { min(max($0, 1), 12) }
        template.repeatStyleID =
            normalizedRepeatStyleID(template.repeatStyleID)
        template.hour = min(max(template.hour, 0), 23)
        template.minute = min(max(template.minute, 0), 59)
        template.deadlineHour = template.deadlineHour.map { min(max($0, 0), 23) }
        template.deadlineMinute = template.deadlineMinute.map { min(max($0, 0), 59) }
        if template.deadlineKind == .none { template.autoExpire = false }
        template.estimateMinutes = template.estimateMinutes.map { min(max($0, 0), 1440) }
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        for name in template.tags {
            tagKinds[name] = .task
        }
        save()
    }

    /// A deleted tag leaves templates in place, with
    /// only that tag removed from each combination.
    func clearTemplateTag(_ tag: String) {
        var changed = false
        for index in templates.indices
        where templates[index].tags.contains(tag) {
            templates[index].tags = TaskTags.removing(
                [tag], from: templates[index].tags)
            changed = true
        }
        if changed { save() }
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

    /// Whether `schedule` is scheduled on the logical day `day`
    /// (any time within that calendar date is accepted), with
    /// the normal-day shift applied: a base day that is not a
    /// normal day moves to the next / previous normal day when
    /// the schedule asks for it. Schedules without a shift
    /// keep their base days unchanged.
    nonisolated static func isScheduled(_ schedule: RepeatSchedule, on day: Date) -> Bool {
        isScheduled(
            schedule, on: day,
            overrides: needsDayPeriods(schedule)
                ? DayPeriodStore.load() : [])
    }

    /// Whether judging this schedule needs the registered
    /// 過ごし方 periods at all. Bulk callers load them once
    /// and pass them in, instead of every judged day
    /// reading them from the database again.
    nonisolated static func needsDayPeriods(
        _ schedule: RepeatSchedule
    ) -> Bool {
        schedule.normalDayShift != .none
            || schedule.kind.isDayKindBased
    }

    nonisolated static func isScheduled(
        _ schedule: RepeatSchedule, on day: Date,
        overrides: [DayPeriodOverride]
    ) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: day)
        switch schedule.normalDayShift {
        case .none:
            return isBaseScheduled(
                schedule, on: day, overrides: overrides)
        case .forward, .backward:
            return shiftedScheduledDay(
                schedule, equals: day, overrides: overrides)
        }
    }

    private nonisolated static func isNormalDay(_ day: Date,
                                                overrides: [DayPeriodOverride]) -> Bool {
        DayTypeCalendar.kind(for: day, overrides: overrides) == .normal
    }

    /// Whether some base day of `schedule` shifts onto `day`.
    /// Forward: `day` must be a normal day, and a base day must
    /// fall in (previous normal day, `day`] — every day between
    /// that base day and `day` is then not normal, so the base
    /// day moves forward onto `day` (a base day on `day` itself
    /// stays). Backward is the mirror image. The search is
    /// capped at a year so a long all-rest period cannot loop.
    private nonisolated static func shiftedScheduledDay(
        _ schedule: RepeatSchedule, equals day: Date,
        overrides: [DayPeriodOverride]
    ) -> Bool {
        let calendar = Calendar.current
        guard isNormalDay(day, overrides: overrides) else { return false }
        let step = schedule.normalDayShift == .forward ? -1 : 1
        var cursor = day
        for _ in 0...366 {
            if isBaseScheduled(
                schedule, on: cursor, overrides: overrides) {
                return true
            }
            guard let next = calendar.date(byAdding: .day, value: step, to: cursor)
            else { return false }
            // Stop at the neighbouring normal day: a base day
            // beyond it shifts onto that day, not onto `day`.
            if isNormalDay(next, overrides: overrides) { return false }
            cursor = next
        }
        return false
    }

    /// Whether `day` is a base scheduled day of `schedule`,
    /// before any normal-day shift.
    private nonisolated static func isBaseScheduled(
        _ schedule: RepeatSchedule, on day: Date,
        overrides: [DayPeriodOverride]
    ) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: day)
        let start = calendar.startOfDay(for: schedule.startDay)
        guard day >= start else { return false }
        if let endDay = schedule.endDay, day > calendar.startOfDay(for: endDay) {
            return false
        }
        let weekday = calendar.component(.weekday, from: day)
        // Monthly kinds land only in every n-th month counted
        // from the start day's month, so the anchor month (and
        // with it the parity of a 2-month / 3-month repeat) is
        // kept by the start day itself.
        switch schedule.kind {
        case let kind where kind.isMonthlyKind:
            let months = (calendar.component(.year, from: day)
                            - calendar.component(.year, from: start)) * 12
                + calendar.component(.month, from: day)
                - calendar.component(.month, from: start)
            guard months % max(schedule.intervalValue, 1) == 0
            else { return false }
        default:
            break
        }
        switch schedule.kind {
        case .once:
            return day == start
        case .daily:
            return true
        case .dayStyle:
            // A deleted (or unknown) style matches no day;
            // the schedule keeps naming it as it is. The
            // style list is read only for a day that already
            // counts as that style.
            guard let styleID = schedule.styleID,
                  DayTypeCalendar.kind(for: day, overrides: overrides)
                    .rawValue == styleID
            else { return false }
            return schedule.hasActiveDayStyle
        case .weekdays:
            return (2...6).contains(weekday)
        case .weekends:
            return weekday == 1 || weekday == 7
        case .weekly:
            return schedule.weekdays.contains(weekday)
        case .monthly:
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return calendar.component(.day, from: day) == min(schedule.monthDay, lastDay)
        case .monthlyWeekday:
            guard let targetWeekday = schedule.weekdays.sorted().first,
                  weekday == targetWeekday else { return false }
            let dayOfMonth = calendar.component(.day, from: day)
            if schedule.monthDay >= 5 {
                // 最終: no same weekday left in this month.
                let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
                return dayOfMonth + 7 > lastDay
            }
            return (dayOfMonth - 1) / 7 + 1 == max(schedule.monthDay, 1)
        case .monthlyDayStyle, .monthlyLastDayStyle:
            // The nth day of the month counting as the
            // named 過ごし方, or its last such day. A
            // deleted (or unknown) named style matches no
            // day, as with `.dayStyle`.
            guard let targetStyleID = schedule.styleID
            else { return false }
            guard DayTypeCalendar.kind(for: day, overrides: overrides)
                    .rawValue == targetStyleID
            else { return false }
            if !schedule.hasActiveDayStyle {
                return false
            }
            guard let month = calendar.dateInterval(of: .month, for: day)
            else { return false }
            var styleDays: [Date] = []
            var cursor = calendar.startOfDay(for: month.start)
            while cursor < month.end {
                if DayTypeCalendar.kind(for: cursor, overrides: overrides)
                    .rawValue == targetStyleID {
                    styleDays.append(cursor)
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor)
                else { break }
                cursor = next
            }
            if schedule.kind == .monthlyLastDayStyle {
                return styleDays.last == day
            }
            let nth = max(schedule.monthDay, 1)
            return styleDays.indices.contains(nth - 1)
                && styleDays[nth - 1] == day
        case .monthlyLastDay:
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return calendar.component(.day, from: day) == lastDay
        case .yearly:
            // Every n-th year counted from the start day's
            // year, on the stored month and day. A day past the
            // end of a short month (29 February in a common
            // year) lands on that month's last day, like the
            // monthly kind.
            let years = calendar.component(.year, from: day)
                - calendar.component(.year, from: start)
            guard years % max(schedule.intervalValue, 1) == 0,
                  calendar.component(.month, from: day)
                    == schedule.yearMonthValue
            else { return false }
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return calendar.component(.day, from: day)
                == min(schedule.monthDay, lastDay)
        case .everyDays:
            let diff = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return diff % max(schedule.intervalValue, 1) == 0
        case .everyWeeks:
            let diff = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return diff % (7 * max(schedule.intervalValue, 1)) == 0
        }
    }

    /// Scheduled days of `schedule` within `from`...`through`, also clipped
    /// to the schedule's start and end days. Returned as start-of-day dates
    /// in ascending order. The notification side can use this to look ahead
    /// at future occurrences that have not been generated yet.
    nonisolated static func occurrenceDates(
        for schedule: RepeatSchedule,
        from: Date,
        through: Date,
        overrides: [DayPeriodOverride]? = nil
    ) -> [Date] {
        let overrides = overrides
            ?? (needsDayPeriods(schedule)
                ? DayPeriodStore.load() : [])
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: from)
        var last = calendar.startOfDay(for: through)
        // A shifted occurrence can land outside the base
        // schedule's start / end days by the length of a rest
        // stretch, so the scan window is widened and each day
        // is judged by isScheduled, which still requires the
        // base day itself to be inside the schedule.
        if schedule.normalDayShift != .none {
            day = calendar.date(byAdding: .day, value: -62, to: day) ?? day
            last = calendar.date(byAdding: .day, value: 62, to: last) ?? last
        } else {
            day = max(day, calendar.startOfDay(for: schedule.startDay))
            if let endDay = schedule.endDay {
                last = min(last, calendar.startOfDay(for: endDay))
            }
        }
        let windowStart = calendar.startOfDay(for: from)
        let windowEnd = calendar.startOfDay(for: through)
        guard day <= last else { return [] }
        var result: [Date] = []
        while day <= last {
            if day >= windowStart, day <= windowEnd,
               isScheduled(schedule, on: day, overrides: overrides) {
                result.append(day)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// Task-definition form of the shared schedule check, kept
    /// so task callers do not each convert by hand.
    nonisolated static func isScheduled(_ definition: TaskDefinition,
                                        on day: Date) -> Bool {
        isScheduled(definition.repeatSchedule, on: day)
    }

    /// Task-definition form of the shared occurrence scan.
    nonisolated static func occurrenceDates(
        for definition: TaskDefinition,
        from: Date,
        through: Date,
        overrides: [DayPeriodOverride]? = nil
    ) -> [Date] {
        occurrenceDates(for: definition.repeatSchedule,
                        from: from, through: through,
                        overrides: overrides)
    }

    /// The next moment a reminder with `schedule` at `hour`:
    /// `minute` should fire after `after`, or nil when the
    /// schedule has no such moment (a one-off already past, an
    /// end day already past, or no weekday chosen). Only this
    /// one next moment is ever reserved; reservations are
    /// rebuilt when the app opens, state changes, and at day
    /// rollover, so a far-off occurrence enters the search
    /// window long before it is due.
    nonisolated static func nextFireDate(
        schedule: RepeatSchedule, hour: Int, minute: Int,
        boundary: DayBoundary, after: Date = Date()
    ) -> Date? {
        let calendar = Calendar.current
        if schedule.kind == .once {
            let fire = boundary.notificationStart(
                scheduledDay: schedule.startDay,
                hour: hour, minute: minute)
            return fire > after ? fire : nil
        }
        if schedule.kind == .weekly || schedule.kind == .monthlyWeekday,
           schedule.weekdays.isEmpty {
            return nil
        }
        var day = boundary.logicalDate(for: after)
        // The search window covers the longest interval the
        // editor offers (10 years) with room to spare; an end
        // day caps it sooner, apart from the normal-day shift
        // landing after the end day.
        let intervalDays: Int
        switch schedule.kind {
        case .yearly:
            intervalDays = max(schedule.intervalValue, 1) * 366
        case let kind where kind.isMonthlyKind:
            intervalDays = max(schedule.intervalValue, 1) * 32
        case .everyDays:
            intervalDays = max(schedule.intervalValue, 1)
        case .everyWeeks:
            intervalDays = max(schedule.intervalValue, 1) * 7
        default:
            intervalDays = 0
        }
        var limit = calendar.date(
            byAdding: .day,
            value: max(800, intervalDays + 400), to: day) ?? day
        if let endDay = schedule.endDay {
            let endLimit = calendar.date(
                byAdding: .day, value: 366,
                to: calendar.startOfDay(for: endDay)) ?? endDay
            limit = min(limit, endLimit)
        }
        let overrides = needsDayPeriods(schedule)
            ? DayPeriodStore.load() : []
        while day <= limit {
            if isScheduled(schedule, on: day, overrides: overrides) {
                let fire = boundary.notificationStart(
                    scheduledDay: day, hour: hour, minute: minute)
                if fire > after { return fire }
            }
            guard let next = calendar.date(
                byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }

    func occurrenceDates(for definition: TaskDefinition, from: Date, through: Date) -> [Date] {
        Self.occurrenceDates(for: definition, from: from, through: through)
    }

    /// Ends pending occurrences whose deadline has passed and whose
    /// definition has automatic expiry on, as 期限切れ. A started
    /// occurrence expires too, with no exception. Returns true when
    /// a started occurrence expired, so the caller can stop the
    /// Pomodoro timer / Live Activity for it.
    @discardableResult
    func expireOverdueTasks(now: Date = Date()) -> Bool {
        var state = currentState
        let result = Self.expireInState(&state, boundary: dayBoundary, now: now)
        if result.changed {
            adopt(state)
            save()
        }
        return result.startedExpired
    }

    private nonisolated static func expireInState(
        _ state: inout State, boundary: DayBoundary, now: Date
    ) -> (changed: Bool, startedExpired: Bool) {
        var changed = false
        var startedExpired = false
        for index in state.occurrences.indices {
            let occurrence = state.occurrences[index]
            // A pending occurrence left behind by a deleted
            // definition expires by its frozen definition,
            // like any other pending occurrence.
            guard occurrence.status == .pending,
                  let definition = state.displayDefinition(
                      for: occurrence)
            else { continue }
            // The deadline and automatic expiry this occurrence
            // follows, with its overrides applied.
            let effective = EffectiveTaskValues(
                definition: definition, occurrence: occurrence)
            guard effective.hasScheduledDate,
                  effective.autoExpires,
                  let deadline = effective.deadlineDate(
                      effectiveDay: occurrence.effectiveDay, boundary: boundary),
                  deadline <= now else { continue }
            if let startedAt = optionalDateWithSecondsZeroed(
                    occurrence.startedAt) {
                startedExpired = true
                if deadline >= startedAt {
                    state.occurrences[index].actualSeconds =
                        Int(deadline.timeIntervalSince(startedAt))
                }
            }
            freezeOccurrence(at: index, in: &state)
            state.occurrences[index].status = .expired
            state.occurrences[index].expiredAt = deadline
            state.occurrences[index].finishedLogicalDay =
                boundary.operationLogicalDay(at: deadline)
            state.occurrences[index].startedAt = nil
            state.occurrences[index].actualStartedAt = nil
            DoneHistoryStore.removeAll(kind: .task, sourceID: occurrence.id)
            changed = true
        }
        return (changed, startedExpired)
    }


    /// Prepares a 通常の日／休みの日 period change without
    /// creating or deleting any of today's tasks yet.
    ///
    /// Past days the change makes newly scheduled are
    /// remembered in `skippedScheduledDays` (the same record
    /// generation already uses for days it must not
    /// backfill), so a later launch or foreground generation
    /// does not create them. When today's own kind changed,
    /// definitions newly scheduled today are likewise held
    /// as skipped until the user chooses: choosing 反映しない,
    /// or the app ending before the choice, therefore never
    /// creates that day's task. The returned plan counts
    /// what 反映する would create, safely delete, and keep;
    /// nil means today's kind did not change, or nothing
    /// would change, so no confirmation is needed.
    func prepareDayPeriodChange(
        oldPeriods: [DayPeriodOverride],
        newPeriods: [DayPeriodOverride],
        now: Date = Date()
    ) -> DayPeriodTaskReflectionPlan? {
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        let todayChanged = DayTypeCalendar.kind(
            for: logicalToday, overrides: oldPeriods)
            != DayTypeCalendar.kind(
                for: logicalToday, overrides: newPeriods)
        var state = currentState
        var changed = false
        var plan = DayPeriodTaskReflectionPlan(day: logicalToday)

        func rememberSkipped(_ day: Date, definitionID: UUID) {
            guard let index = state.definitions.firstIndex(
                where: { $0.id == definitionID }) else { return }
            var days = state.definitions[index]
                .skippedScheduledDays ?? []
            guard !days.contains(where: {
                calendar.startOfDay(for: $0) == day
            }) else { return }
            days.append(day)
            state.definitions[index].skippedScheduledDays = days
            changed = true
        }

        // Loaded once, only when a deletion candidate needs
        // them: a task with done history or a points award
        // is never deleted here.
        var historyIDs: Set<UUID>?
        var points: RewardPointsStore?
        func hasHistoryOrPoints(_ occurrenceID: UUID) -> Bool {
            if historyIDs == nil {
                historyIDs = Set(DoneHistoryStore.load()
                    .filter { $0.kind == .task }
                    .map(\.sourceID))
            }
            if historyIDs?.contains(occurrenceID) == true {
                return true
            }
            if points == nil { points = RewardPointsStore() }
            return points?.hasAwarded(
                key: "task-\(occurrenceID.uuidString)|done") == true
        }

        func isSafelyDeletable(
            _ occurrence: TaskOccurrence,
            definition: TaskDefinition
        ) -> Bool {
            occurrence.status == .pending
                && definition.repeatKind != .once
                && definition.originDefinitionID == nil
                && definition.deletedAt == nil
                && !state.isDeletedDefinition(id: definition.id)
                && occurrence.startedAt == nil
                && occurrence.actualSeconds == nil
                && occurrence.completedAt == nil
                && occurrence.skippedAt == nil
                && occurrence.expiredAt == nil
                && occurrence.postponedToDay == nil
                && !occurrence.hasOverrides
                && occurrence.extraMemo
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty
                && !occurrence.manuallyCreated
                && occurrence.actualCalendarDay == nil
                && occurrence.hasFinishedBefore != true
                && occurrence.frozenVersionID == nil
                && occurrence.pausedCompletion != true
                && !hasHistoryOrPoints(occurrence.id)
        }

        let yesterday = calendar.date(
            byAdding: .day, value: -1, to: logicalToday)
        for definition in state.allDefinitions
        where definition.repeatKind != .once
            && definition.originDefinitionID == nil
            && Self.needsDayPeriods(definition.repeatSchedule) {
            let schedule = definition.repeatSchedule
            let isCurrent = state.definitions.contains {
                $0.id == definition.id
            }

            // Past days: never created, never deleted. Only
            // the newly scheduled ones need remembering, so
            // generation cannot backfill them later.
            if isCurrent, definition.generatesOccurrences,
               let yesterday, yesterday >= definition.startDay {
                let oldDays = Set(Self.occurrenceDates(
                    for: schedule, from: definition.startDay,
                    through: yesterday, overrides: oldPeriods))
                let newDays = Set(Self.occurrenceDates(
                    for: schedule, from: definition.startDay,
                    through: yesterday, overrides: newPeriods))
                let existingDays = Set(state.occurrences
                    .filter {
                        $0.definitionID == definition.id
                            && !$0.manuallyCreated
                    }
                    .map { calendar.startOfDay(for: $0.scheduledDay) })
                for day in newDays.subtracting(oldDays)
                where !existingDays.contains(day) {
                    rememberSkipped(day, definitionID: definition.id)
                }
            }

            guard todayChanged else { continue }
            let wasScheduled = Self.isScheduled(
                schedule, on: logicalToday, overrides: oldPeriods)
            let isScheduledNow = Self.isScheduled(
                schedule, on: logicalToday, overrides: newPeriods)
            guard wasScheduled != isScheduledNow else { continue }
            let todayOccurrences = state.occurrences.filter {
                $0.definitionID == definition.id
                    && !$0.manuallyCreated
                    && calendar.startOfDay(for: $0.scheduledDay)
                        == logicalToday
            }

            if isScheduledNow {
                guard isCurrent, definition.generatesOccurrences,
                      todayOccurrences.isEmpty else { continue }
                if definition.skipsNextIfPendingExists,
                   Self.hasPendingInState(
                    state,
                    forRepeatOriginID: definition.repeatOriginID) {
                    // Generation would skip today while the
                    // earlier occurrence is pending; remember
                    // it the same way, and do not offer to
                    // create against that setting.
                    rememberSkipped(
                        logicalToday, definitionID: definition.id)
                } else {
                    // Held as skipped until the user chooses
                    // 反映する, which removes the record again.
                    rememberSkipped(
                        logicalToday, definitionID: definition.id)
                    plan.createDefinitionIDs.append(definition.id)
                }
            } else {
                for occurrence in todayOccurrences
                where occurrence.status != .deleted {
                    if isCurrent,
                       isSafelyDeletable(occurrence,
                                         definition: definition) {
                        plan.deleteOccurrenceIDs.append(occurrence.id)
                    } else {
                        plan.keepCount += 1
                    }
                }
            }
        }

        if changed {
            adopt(state)
            save()
        }
        return todayChanged && !plan.isEmpty ? plan : nil
    }

    /// Applies a plan the user chose to reflect: today's
    /// newly scheduled occurrences are created (their held
    /// skipped record is removed first), and today's safely
    /// deletable occurrences are removed outright, so
    /// changing the kind back can create that day again.
    /// Started, edited and finished occurrences, and every
    /// record, photo and point, stay untouched.
    func applyDayPeriodTaskReflection(
        _ plan: DayPeriodTaskReflectionPlan, now: Date = Date()
    ) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: plan.day)
        var state = currentState
        var changed = false

        let deleteIDs = Set(plan.deleteOccurrenceIDs)
        let beforeCount = state.occurrences.count
        state.occurrences.removeAll {
            deleteIDs.contains($0.id) && $0.status == .pending
                && $0.startedAt == nil && !$0.hasOverrides
                && !$0.manuallyCreated
                && $0.postponedToDay == nil
                && calendar.startOfDay(for: $0.scheduledDay) == day
        }
        changed = changed || state.occurrences.count != beforeCount

        let periods = DayPeriodStore.load()
        for definitionID in plan.createDefinitionIDs {
            guard let index = state.definitions.firstIndex(
                where: { $0.id == definitionID }) else { continue }
            let definition = state.definitions[index]
            guard definition.generatesOccurrences,
                  definition.repeatKind != .once,
                  Self.isScheduled(
                    definition.repeatSchedule, on: day,
                    overrides: periods),
                  !state.occurrences.contains(where: {
                      $0.definitionID == definitionID
                          && !$0.manuallyCreated
                          && calendar.startOfDay(
                            for: $0.scheduledDay) == day
                  }) else { continue }
            if definition.skipsNextIfPendingExists,
               Self.hasPendingInState(
                state,
                forRepeatOriginID: definition.repeatOriginID) {
                continue
            }
            if var days = state.definitions[index]
                .skippedScheduledDays,
               days.contains(where: {
                   calendar.startOfDay(for: $0) == day
               }) {
                days.removeAll {
                    calendar.startOfDay(for: $0) == day
                }
                state.definitions[index].skippedScheduledDays =
                    days.isEmpty ? nil : days
                changed = true
            }
            state.occurrences.append(TaskOccurrence(
                definitionID: definitionID, scheduledDay: day))
            changed = true
        }

        if changed {
            adopt(state)
            save()
            // A task created after its deadline ends as
            // 期限切れ right away, as generation would do,
            // without generating any other day here.
            expireOverdueTasks(now: now)
        }
    }

    /// Creates due occurrences for enabled definitions, from their start day
    /// through the logical today (or their end day, whichever is earlier).
    /// Existing occurrences are never duplicated, whatever their status, so
    /// an unfinished Monday occurrence stays on Tuesday while Wednesday's is
    /// added. Future pending occurrences that no longer match an edited
    /// definition are removed; past and today's pending occurrences are
    /// kept, and a stopped definition generates nothing new but keeps its
    /// existing pending occurrences. Overdue auto-expire occurrences end
    /// as 期限切れ first. Returns true when a started occurrence expired.
    @discardableResult
    func generateOccurrences(now: Date = Date()) -> Bool {
        var state = currentState
        let result = Self.generateInState(&state, boundary: dayBoundary, now: now)
        if result.changed {
            adopt(state)
            save()
        }
        return result.startedExpired
    }

    /// Generation as every entrance that can expire a started
    /// task runs it: screen, home-screen update and day
    /// rollover all stop the Pomodoro timer when a started
    /// occurrence expires, through this one wrapper. Callers
    /// that only generate (edits, store init) keep using
    /// `generateOccurrences()` directly, as before.
    @discardableResult
    func generateOccurrencesEndingPomodoroIfNeeded(
        now: Date = Date()
    ) -> Bool {
        let startedExpired = generateOccurrences(now: now)
        if startedExpired {
            PomodoroStore.perform(action: "end")
        }
        return startedExpired
    }

    private nonisolated static func generateInState(
        _ state: inout State, boundary: DayBoundary, now: Date
    ) -> (changed: Bool, startedExpired: Bool) {
        let calendar = Calendar.current
        let logicalToday = boundary.logicalDate(for: now)
        let expiry = expireInState(&state, boundary: boundary, now: now)
        var changed = expiry.changed

        // Occurrences are never dropped here for having no
        // active definition: a deleted definition's
        // occurrences stay on their frozen version, and a
        // definition row missing entirely is rebuilt as
        // deleted by the load/save repair, not deleted here.

        // Finished occurrences keep the logical day they were
        // finished on. Ones finished before that day was kept
        // freeze the interpretation under the current
        // boundary; saved day records are never recomputed.
        for index in state.occurrences.indices
        where state.occurrences[index].status != .pending
            && state.occurrences[index].finishedLogicalDay == nil {
            if let operatedAt = state.occurrences[index].operatedAt {
                state.occurrences[index].finishedLogicalDay =
                    boundary.operationLogicalDay(at: operatedAt)
                changed = true
            }
        }

        // Occurrences with an entered actual date keep that
        // date when the day boundary changes; only their
        // logical-day classification is recomputed. Manual
        // occurrences saved before the actual date was kept
        // freeze the date derived under the current boundary.
        for index in state.occurrences.indices
        where state.occurrences[index].status == .pending {
            var occurrence = state.occurrences[index]
            guard let definition = state.displayDefinition(
                for: occurrence),
                  definition.repeatKind != .once else { continue }
            let effective = EffectiveTaskValues(
                definition: definition, occurrence: occurrence)
            guard effective.hasScheduledDate else { continue }
            if occurrence.actualCalendarDay == nil,
               occurrence.manuallyCreated {
                occurrence.actualCalendarDay = boundary.calendarDay(
                    logicalDay: occurrence.effectiveDay,
                    hasStartTime: effective.hasStartTime,
                    hour: effective.hour, minute: effective.minute)
                state.occurrences[index] = occurrence
                changed = true
            }
            guard let actualDay = occurrence.actualCalendarDay
            else { continue }
            let expectedLogical = boundary.logicalDay(
                calendarDay: actualDay,
                hasStartTime: effective.hasStartTime,
                hour: effective.hour, minute: effective.minute)
            if occurrence.manuallyCreated {
                if calendar.startOfDay(for: occurrence.scheduledDay)
                    != expectedLogical {
                    occurrence.scheduledDay = expectedLogical
                    occurrence.postponedToDay = nil
                    state.occurrences[index] = occurrence
                    changed = true
                }
            } else if occurrence.postponedToDay != nil {
                let newPostponed = expectedLogical
                    == calendar.startOfDay(for: occurrence.scheduledDay)
                    ? nil : expectedLogical
                if occurrence.postponedToDay != newPostponed {
                    occurrence.postponedToDay = newPostponed
                    state.occurrences[index] = occurrence
                    changed = true
                }
            }
        }

        // One period read for the whole generation pass,
        // shared by every definition and judged day.
        let dayPeriods = state.definitions.contains {
            needsDayPeriods($0.repeatSchedule)
        } ? DayPeriodStore.load() : []
        for definition in state.definitions where definition.generatesOccurrences {
            // Remove future pending occurrences outside the edited schedule.
            // A remaining task from pausing is a one-off definition of its
            // own, so it is not removed by the origin definition's schedule.
            // A postponed occurrence keeps its original scheduled day, so
            // it still matches the schedule here.
            let beforeRemoval = state.occurrences.count
            state.occurrences.removeAll { occurrence in
                occurrence.definitionID == definition.id
                    // A schedule judged by 通常の日／休みの日
                    // keeps its future occurrences: changing
                    // the periods reflects into today only,
                    // and generation must not take a future
                    // task back for the new kind. The
                    // creation schedule and notifications
                    // still follow the new periods.
                    && !needsDayPeriods(definition.repeatSchedule)
                    && occurrence.status == .pending
                    // An occurrence edited for that time only is
                    // kept even when the edited definition no
                    // longer schedules its day, and a manually
                    // created occurrence is the user's own task
                    // whatever day they chose for it.
                    && !occurrence.hasOverrides
                    && occurrence.overrideHasScheduledDate != false
                    && !occurrence.manuallyCreated
                    // A frozen occurrence is left behind, not
                    // a schedule entry the edited definition
                    // can take back.
                    && occurrence.frozenVersionID == nil
                    && occurrence.hasFinishedBefore != true
                    && calendar.startOfDay(for: occurrence.scheduledDay) > logicalToday
                    && !isScheduled(
                        definition.repeatSchedule,
                        on: occurrence.scheduledDay,
                        overrides: dayPeriods)
            }
            changed = changed || state.occurrences.count != beforeRemoval

            // Manually created occurrences do not count as the
            // scheduled occurrence for their day, so automatic
            // generation still creates the scheduled one when
            // skipping while pending is off. (When it is on, a
            // pending manual occurrence blocks generation
            // through the pending check below.)
            let existingDays = Set(
                state.occurrences
                    .filter {
                        $0.definitionID == definition.id
                            && !$0.manuallyCreated
                    }
                    .map { calendar.startOfDay(for: $0.scheduledDay) }
            )
            let skippedDays = Set(
                (definition.skippedScheduledDays ?? []).map {
                    calendar.startOfDay(for: $0)
                }
            )
            // A one-off task is an independent occurrence from
            // the start, even when its day is still in the
            // future: it exists as data right away, so the
            // future-task list shows the task itself rather
            // than its definition. It is created once only;
            // any existing occurrence (including a deleted
            // one) means it already happened.
            let dueDays: [Date]
            if definition.repeatKind == .once {
                // The definition date is the actual calendar
                // date; with a start time before the day
                // boundary the task belongs to the previous
                // logical day (12/27 3:00 with a 4:00 boundary
                // is the 12/26 task). An existing pending
                // occurrence saved under the old date-only
                // reading is moved to that logical day in
                // place, never duplicated or deleted. A moved
                // occurrence (postponed) keeps its moved day.
                let logicalDay = boundary.logicalDay(
                    calendarDay: definition.startDay,
                    hasStartTime: definition.hasStartTimeValue,
                    hour: definition.hour, minute: definition.minute)
                if definition.isDatelessOneOff,
                   state.occurrences.contains(where: {
                       $0.definitionID == definition.id
                   }) {
                    // The one dateless occurrence already
                    // exists (or existed); never recreate it.
                    dueDays = []
                } else if let index = state.occurrences.firstIndex(where: {
                    $0.definitionID == definition.id
                        && $0.status == .pending
                        && $0.postponedToDay == nil
                        && $0.frozenVersionID == nil
                        && $0.hasFinishedBefore != true
                }) {
                    let effective = EffectiveTaskValues(
                        definition: definition,
                        occurrence: state.occurrences[index])
                    let expected = boundary.logicalDay(
                        calendarDay: definition.startDay,
                        hasStartTime: effective.hasStartTime,
                        hour: effective.hour, minute: effective.minute)
                    if calendar.startOfDay(
                        for: state.occurrences[index].scheduledDay)
                        != expected {
                        state.occurrences[index].scheduledDay = expected
                        changed = true
                    }
                    dueDays = []
                } else {
                    dueDays = state.occurrences.contains {
                        $0.definitionID == definition.id
                    } ? [] : [logicalDay]
                }
            } else {
                dueDays = occurrenceDates(
                    for: definition,
                    from: definition.startDay,
                    through: logicalToday,
                    overrides: dayPeriods)
            }
            var missingDays = dueDays.filter {
                !existingDays.contains($0) && !skippedDays.contains($0)
            }
            // A daily-discard repeat (deadline + automatic expiry)
            // only gets today's occurrence after days away; missed
            // days are not created just to expire. They are
            // remembered as skipped so they are not backfilled.
            if definition.repeatKind != .once,
               definition.autoExpires, definition.deadlineKind != .none {
                let pastDays = missingDays.filter { $0 < logicalToday }
                if !pastDays.isEmpty,
                   let index = state.definitions.firstIndex(where: { $0.id == definition.id }) {
                    var days = state.definitions[index].skippedScheduledDays ?? []
                    for day in pastDays
                    where !days.contains(where: { calendar.startOfDay(for: $0) == day }) {
                        days.append(day)
                    }
                    state.definitions[index].skippedScheduledDays = days
                    changed = true
                }
                missingDays = missingDays.filter { $0 >= logicalToday }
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
                if definition.repeatKind != .once,
                   definition.skipsNextIfPendingExists,
                   hasPendingInState(state, forRepeatOriginID: definition.repeatOriginID) {
                    if let index = state.definitions.firstIndex(where: { $0.id == definition.id }) {
                        var days = state.definitions[index].skippedScheduledDays ?? []
                        if !days.contains(where: { calendar.startOfDay(for: $0) == day }) {
                            days.append(day)
                            state.definitions[index].skippedScheduledDays = days
                            changed = true
                        }
                    }
                    continue
                }
                state.occurrences.append(TaskOccurrence(definitionID: definition.id, scheduledDay: day))
                changed = true
            }
        }

        // Occurrences just created for a past day (or earlier today)
        // with a deadline already passed expire right away, keeping
        // their record.
        let secondExpiry = expireInState(&state, boundary: boundary, now: now)
        changed = changed || secondExpiry.changed
        return (changed, expiry.startedExpired || secondExpiry.startedExpired)
    }

    private nonisolated static func hasPendingInState(
        _ state: State, forRepeatOriginID originID: UUID
    ) -> Bool {
        // Deleted definitions included: a pending occurrence
        // left behind by one still belongs to its repeat and
        // still blocks the next scheduled occurrence.
        let definitionsByID = Dictionary(
            state.allDefinitions.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        return state.occurrences.contains { occurrence in
            occurrence.status == .pending
                && definitionsByID[occurrence.definitionID]?.repeatOriginID == originID
        }
    }

    // MARK: Cards

    /// Cards to show now: pending occurrences scheduled up to the logical
    /// today, plus occurrences completed or skipped on the logical today.
    /// Deleted and future occurrences are not shown.
    func visibleCards(now: Date = Date()) -> [TaskCardData] {
        cards(now: now)
    }

    /// Fills in each task entry's scheduled start / deadline
    /// moments for the widget snapshot, so the widget extension
    /// runs the same remaining-task Live Activity selection as
    /// the app. Carry-over occurrences keep their own effective
    /// day; future occurrences use the snapshot day.
    func enrichWidgetEntries(
        _ entries: [PhoneWidgetEntry],
        logicalDay: Date,
        boundary: DayBoundary
    ) -> [PhoneWidgetEntry] {
        widgetEntryEnricher()(entries, logicalDay, boundary)
    }

    /// The enriching closure with its lookup dictionaries
    /// built once, for a snapshot spanning several days.
    func widgetEntryEnricher()
        -> ([PhoneWidgetEntry], Date, DayBoundary)
            -> [PhoneWidgetEntry] {
        // Future entries are scheduled repeats, so only
        // active definitions resolve them; real occurrences
        // resolve through their frozen version when they
        // have one, so a deleted definition's pending
        // occurrence keeps its start / deadline moments.
        let definitionsByID = Dictionary(
            definitions.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let state = currentState
        let occurrencesByID = Dictionary(
            occurrences.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        return { entries, logicalDay, boundary in
            entries.map { entry in
            guard entry.kind == "task" else { return entry }
            var entry = entry
            let definition: TaskDefinition?
            let occurrence: TaskOccurrence?
            let effectiveDay: Date
            if entry.id.hasPrefix("task-future-") {
                // "task-future-<definitionUUID>-<epoch>"
                let rest = entry.id.dropFirst("task-future-".count)
                let uuidText = rest.prefix(36)
                definition = UUID(uuidString: String(uuidText))
                    .flatMap { definitionsByID[$0] }
                occurrence = nil
                effectiveDay = logicalDay
            } else if entry.id.hasPrefix("task-"),
                      let occurrenceID = UUID(
                        uuidString: String(entry.id.dropFirst(5))),
                      let found = occurrencesByID[occurrenceID] {
                definition = state.displayDefinition(for: found)
                occurrence = found
                effectiveDay = found.effectiveDay
            } else {
                return entry
            }
            guard let definition else { return entry }
            let effective = EffectiveTaskValues(
                definition: definition, occurrence: occurrence)
            entry.scheduledStartAt = effective.scheduledStartDate(
                effectiveDay: effectiveDay, boundary: boundary)
            entry.deadlineAt = effective.deadlineDate(
                effectiveDay: effectiveDay, boundary: boundary)
            // 明日にする needs a date; a dateless task never
            // offers it in the widget.
            entry.canPostponeToTomorrow = effective.hasScheduledDate
            return entry
            }
        }
    }

    /// Same set as `visibleCards(now:)`; whether each card counts towards a
    /// badge is decided by the caller.
    func targetCards(now: Date = Date()) -> [TaskCardData] {
        cards(now: now)
    }

    /// Every repeating definition, including ones with no
    /// occurrence created today (not scheduled today, skipped
    /// while an earlier occurrence is pending, or stopped).
    func repeatingDefinitions() -> [TaskDefinition] {
        definitions
            .filter { $0.repeatKind != .once }
            .sorted {
                if $0.isEnabled != $1.isEnabled { return $0.isEnabled }
                return $0.createdAt < $1.createdAt
            }
    }

    /// The future-task list: independent occurrences whose
    /// day is still in the future. That is a one-off task
    /// dated tomorrow or later, an occurrence whose date was
    /// moved there, and an occurrence created by hand from a
    /// repeat for a future day. A repeat schedule itself is
    /// never listed here; repeats are confirmed and edited in
    /// the repeating-task list, and their scheduled future
    /// occurrences appear in the normal list when their day
    /// comes.
    func futureOccurrenceCards(now: Date = Date()) -> [TaskCardData] {
        let logicalToday = dayBoundary.logicalDate(for: now)
        let state = currentState
        let lookups = state.cardLookups()
        let cards: [TaskCardData] =
            occurrences.compactMap { occurrence in
            // A future occurrence left behind by a deleted
            // definition stays in this list, frozen.
            guard occurrence.status == .pending,
                  occurrence.effectiveDay > logicalToday,
                  let card = state.card(
                    for: occurrence,
                    definitionsByID: lookups.definitionsByID,
                    versionsByID: lookups.versionsByID),
                  card.effective.hasScheduledDate
            else { return nil }
            return card
        }
        let boundary = dayBoundary
        return FutureTaskSortKey.sorted(cards) { card in
            FutureTaskSortKey(
                day: Calendar.current.startOfDay(
                    for: card.occurrence.effectiveDay),
                start: card.effective.scheduledStartDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                text: card.effective.text)
        }
    }

    /// One-off tasks taken out of today's targets with
    /// 「また今度」 today, for the 「また今度」 section
    /// at the head of the future-task list. Only a
    /// one-off (繰り返しではない) task belongs here:
    /// a repeat occurrence ends when skipped, and a
    /// dateless repeat occurrence, which also stays
    /// pending, is left exactly as it was and never
    /// enters this section. Sites never enter it
    /// either. The mark itself is the existing
    /// `skippedAt`: no new data is stored, the
    /// scheduled day is not moved to tomorrow, and
    /// after the day boundary the mark is no longer
    /// today's, so the section empties and the task
    /// is back in the normal list unfinished, as
    /// before. A task whose day is still in the
    /// future is already in the future list under
    /// its own day, so it is not repeated here; a
    /// dateless one-off has no day to be future by,
    /// whatever its anchor day says.
    func skippedTodayOneOffCards(
        now: Date = Date()
    ) -> [TaskCardData] {
        let logicalToday = dayBoundary.logicalDate(for: now)
        let state = currentState
        let lookups = state.cardLookups()
        let cards: [TaskCardData] =
            occurrences.compactMap { occurrence in
            guard occurrence.status == .pending,
                  let skippedAt = occurrence.skippedAt,
                  dayBoundary.isSameLogicalDay(
                    skippedAt, now),
                  let card = state.card(
                    for: occurrence,
                    definitionsByID: lookups.definitionsByID,
                    versionsByID: lookups.versionsByID),
                  card.definition.repeatKind == .once,
                  !card.effective.hasScheduledDate
                    || occurrence.effectiveDay
                        <= logicalToday
            else { return nil }
            return card
        }
        let boundary = dayBoundary
        return FutureTaskSortKey.sorted(cards) { card in
            FutureTaskSortKey(
                day: card.effective.hasScheduledDate
                    ? Calendar.current.startOfDay(
                        for: card.occurrence.effectiveDay)
                    : logicalToday,
                start: card.effective.scheduledStartDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                text: card.effective.text)
        }
    }

    /// The past-task list: occurrences actually finished
    /// before the logical today (completed, また今度
    /// or expired), newest finished day first and, within a
    /// day, earliest finished time first. Range, tag and
    /// name filtering live in the list screen.
    func pastOccurrenceCards(now: Date = Date()) -> [TaskCardData] {
        let logicalToday = dayBoundary.logicalDate(for: now)
        let state = currentState
        let lookups = state.cardLookups()
        return occurrences.compactMap { occurrence in
            guard let finishedDay = occurrence.finishedDay,
                  finishedDay < logicalToday
            else { return nil }
            return state.card(
                for: occurrence,
                definitionsByID: lookups.definitionsByID,
                versionsByID: lookups.versionsByID)
        }.sorted {
            let lhsDay = $0.occurrence.finishedDay ?? .distantPast
            let rhsDay = $1.occurrence.finishedDay ?? .distantPast
            if lhsDay != rhsDay { return lhsDay > rhsDay }
            let lhsAt = $0.occurrence.operatedAt ?? lhsDay
            let rhsAt = $1.occurrence.operatedAt ?? rhsDay
            if lhsAt != rhsAt { return lhsAt < rhsAt }
            return $0.effective.text < $1.effective.text
        }
    }

    /// Scheduled future occurrences of enabled repeats for
    /// `days` logical days starting on `startDay` (the start
    /// day itself included), for preview only: nothing is
    /// created. A day that already has a real pending
    /// occurrence of the same repeat is not previewed again,
    /// and skipped days are left out. The start day never
    /// goes before the logical tomorrow: this is the future
    /// list, so today and past days are not previewed.
    func futureRepeatPreview(
        startDay: Date = FutureRepeatPreviewSettings
            .defaultStartDay(),
        days: Int,
        now: Date = Date()
    ) -> [TaskRepeatPreviewEntry] {
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        guard let tomorrow = calendar.date(
                byAdding: .day, value: 1, to: logicalToday)
        else { return [] }
        let from = max(
            calendar.startOfDay(for: startDay), tomorrow)
        guard let through = calendar.date(
            byAdding: .day, value: max(days, 1) - 1, to: from)
        else { return [] }
        let existing = Set(occurrences
            .filter { $0.status == .pending }
            .map { "\($0.definitionID.uuidString)|\(calendar.startOfDay(for: $0.effectiveDay).timeIntervalSince1970)" })
        var entries: [TaskRepeatPreviewEntry] = []
        let dayPeriods = definitions.contains {
            Self.needsDayPeriods($0.repeatSchedule)
        } ? DayPeriodStore.load() : []
        for definition in definitions
        where definition.repeatKind != .once && definition.isEnabled {
            // While an earlier occurrence (including a
            // dateless one) is pending and the repeat does
            // not create the next, nothing is previewed:
            // generation would not create it either.
            if definition.skipsNextIfPendingExists,
               hasPendingOccurrence(
                   forRepeatOriginID: definition.repeatOriginID) {
                continue
            }
            let skipped = Set((definition.skippedScheduledDays ?? [])
                .map { calendar.startOfDay(for: $0) })
            for day in Self.occurrenceDates(
                for: definition, from: from, through: through,
                overrides: dayPeriods) {
                let key = "\(definition.id.uuidString)|\(calendar.startOfDay(for: day).timeIntervalSince1970)"
                guard !existing.contains(key), !skipped.contains(day)
                else { continue }
                entries.append(TaskRepeatPreviewEntry(
                    definition: definition, day: day))
            }
        }
        let boundary = dayBoundary
        return FutureTaskSortKey.sorted(entries) { entry in
            FutureTaskSortKey(
                day: entry.day,
                start: entry.definition.scheduledStartDate(
                    effectiveDay: entry.day, boundary: boundary),
                text: entry.definition.text)
        }
    }

    /// Manually creates one occurrence of a repeating
    /// definition with the values from the creation screen,
    /// on the chosen day, whether or not that day is a
    /// scheduled day and whether or not the repeat is
    /// stopped. Manual creation is never blocked by an
    /// existing pending or future occurrence of the same
    /// repeat, not even one for the same day: the user asked
    /// for this task explicitly. The created occurrence is
    /// linked to the repeat and otherwise exactly like a
    /// generated one; values that differ from the definition
    /// are stored as this occurrence's overrides, through the
    /// same path as 「今回分を編集」. While
    /// 「未完了が残っていたら次回分を作らない」 is on, the
    /// pending manual occurrence blocks automatic generation
    /// like any other pending occurrence. Returns the created
    /// card, or nil when the definition is gone or not a
    /// repeat.
    @discardableResult
    func createManualOccurrence(
        definitionID: UUID,
        values: TaskOccurrenceEditValues
    ) -> TaskCardData? {
        guard let definition = definitions.first(where: {
            $0.id == definitionID
        }), definition.repeatKind != .once else { return nil }
        // The chosen date and start time are an actual date
        // and time; the occurrence belongs to the logical day
        // they fall in, which decides the normal list versus
        // the future-task list. A blank date makes a dateless
        // occurrence anchored on today, in the normal list.
        let day = values.effectiveDay.map {
            Calendar.current.startOfDay(for: $0)
        }
        let logicalDay = day.map {
            dayBoundary.logicalDay(
                calendarDay: $0, hasStartTime: values.hasStartTime,
                hour: values.hour, minute: values.minute)
        } ?? dayBoundary.logicalDate(for: Date())
        let occurrence = TaskOccurrence(
            definitionID: definition.id,
            scheduledDay: logicalDay,
            isManuallyCreated: true,
            actualCalendarDay: day,
            overrideHasScheduledDate: day == nil ? false : nil)
        occurrences.append(occurrence)
        save()
        applyOccurrenceEdit(
            cardID: occurrence.id, text: values.text, tags: values.tags,
            hasStartTime: values.hasStartTime, hour: values.hour,
            minute: values.minute,
            estimateMinutes: values.estimateMinutes,
            deadlineKind: values.deadlineKind,
            deadlineHour: values.deadlineHour,
            deadlineMinute: values.deadlineMinute,
            autoExpire: values.autoExpire, memo: values.memo,
            shortcutName: values.shortcutName,
            effectiveDay: day)
        guard let created = occurrences.first(where: {
            $0.id == occurrence.id
        }) else { return nil }
        return currentState.card(for: created)
    }

    func nextScheduledDay(for definition: TaskDefinition, now: Date = Date()) -> Date? {
        // A deleted definition schedules nothing new.
        guard !deletedDefinitions.contains(where: {
            $0.id == definition.id
        }) else { return nil }
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        // Long intervals (n months / n years) can put the next
        // day more than a year out.
        let horizonDays: Int
        switch definition.repeatKind {
        case .yearly:
            horizonDays = 366 * max(definition.intervalValue, 1) + 62
        case let kind where kind.isMonthlyKind:
            horizonDays = max(400, 32 * max(definition.intervalValue, 1) + 62)
        default:
            horizonDays = 400
        }
        let horizon = calendar.date(byAdding: .day, value: horizonDays, to: logicalToday) ?? logicalToday
        return Self.occurrenceDates(for: definition, from: logicalToday, through: horizon).first
    }

    private func cards(now: Date) -> [TaskCardData] {
        let calendar = Calendar.current
        let boundary = dayBoundary
        let logicalToday = boundary.logicalDate(for: now)
        let state = currentState
        // One dictionary build for every card below,
        // instead of scanning the definitions and
        // frozen versions once per occurrence.
        let lookups = state.cardLookups()
        let result = occurrences.compactMap { occurrence -> TaskCardData? in
            guard let card = state.card(
                for: occurrence,
                definitionsByID: lookups.definitionsByID,
                versionsByID: lookups.versionsByID)
            else {
                return nil
            }
            let scheduledDay = occurrence.effectiveDay
            // A dateless pending occurrence is always in the
            // normal list, whatever its anchor day says.
            let datelessPending = occurrence.status == .pending
                && !card.effective.hasScheduledDate
            guard datelessPending || scheduledDay <= logicalToday
            else { return nil }
            switch occurrence.status {
            case .pending:
                break
            case .completed, .skipped:
                let operatedDay = occurrence.finishedLogicalDay
                    ?? boundary.logicalDate(
                        for: occurrence.operatedAt ?? scheduledDay)
                guard operatedDay == logicalToday else { return nil }
            case .expired:
                // Shown on the day it belonged to, like a skipped
                // task, and gone from the list the next day.
                guard scheduledDay == logicalToday else { return nil }
            case .deleted:
                return nil
            }
            // Pending follows the latest definition; finished
            // and left-behind occurrences show their frozen
            // version. Neither is dropped for its definition
            // having been deleted since.
            return card
        }
        // Sort keys built once per card: the comparator
        // used to rebuild each card's effective values
        // and start moment on every comparison. The
        // order itself is unchanged. Dated tasks first,
        // then dateless tasks (the caller puts sites
        // after both); dateless tasks keep creation
        // order. Tasks without a start time sort at
        // the day's start; the start time is each
        // occurrence's effective one.
        let keyed = result.map { card in
            let effective = card.effective
            let day = card.occurrence.effectiveDay
            let start = effective.hasStartTime
                ? boundary.notificationStart(
                    scheduledDay: day,
                    hour: effective.hour,
                    minute: effective.minute)
                : boundary.actualStart(ofLogicalDay: day)
            return (card: card,
                    dateless: !effective.hasScheduledDate,
                    day: day,
                    start: start)
        }
        return keyed.sorted { lhs, rhs in
            if lhs.dateless != rhs.dateless {
                return rhs.dateless
            }
            if lhs.dateless {
                if lhs.card.definition.createdAt
                    != rhs.card.definition.createdAt {
                    return lhs.card.definition.createdAt
                        < rhs.card.definition.createdAt
                }
                if lhs.card.occurrence.scheduledDay
                    != rhs.card.occurrence.scheduledDay {
                    return lhs.card.occurrence.scheduledDay
                        < rhs.card.occurrence.scheduledDay
                }
                return lhs.card.id.uuidString
                    < rhs.card.id.uuidString
            }
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            if lhs.start != rhs.start {
                return lhs.start < rhs.start
            }
            if lhs.card.definition.createdAt
                != rhs.card.definition.createdAt {
                return lhs.card.definition.createdAt
                    < rhs.card.definition.createdAt
            }
            return lhs.card.id.uuidString
                < rhs.card.id.uuidString
        }.map(\.card)
    }

    // MARK: Occurrence actions

    func start(_ card: TaskCardData, at date: Date = Date()) { start(occurrenceID: card.id, at: date) }
    func start(occurrenceID: UUID, at rawDate: Date = Date()) {
        let date = dateWithSecondsZeroed(rawDate)
        guard let index = occurrences.firstIndex(
            where: { $0.id == occurrenceID }) else { return }
        // A later start / completion / skip already moved
        // this occurrence on (for example today's start
        // after yesterday's queued Watch start): settle
        // the old start on its operation day only and
        // leave today's state as it is.
        guard occurrences[index].status == .pending,
              !occurrences[index].hasOperationAfter(date)
        else {
            Self.settleRemovalHistory(
                occurrence: occurrences[index], date: date,
                boundary: dayBoundary)
            return
        }
        // Starting a task taken out for today puts
        // it back into today's targets, like a site.
        // The earliest start stands, so a queued start
        // cannot move a recorded start later.
        if let existing = occurrences[index].startedAt,
           existing <= date { return }
        var occurrence = occurrences[index]
        occurrence.applyStart(at: date)
        occurrences[index] = occurrence
        save()
    }

    func complete(_ card: TaskCardData, at date: Date = Date()) { complete(occurrenceID: card.id, at: date) }
    func complete(_ occurrence: TaskOccurrence, at date: Date = Date()) { complete(occurrenceID: occurrence.id, at: date) }
    func complete(occurrenceID: UUID, at rawDate: Date = Date()) {
        let date = dateWithSecondsZeroed(rawDate)
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }) else { return }
        // A later start / completion / skip already moved
        // this occurrence on (for example started again
        // today after yesterday's queued Watch 済み):
        // settle yesterday's completion into yesterday's
        // done history only and leave today's state as
        // it is.
        guard state.occurrences[index].status == .pending,
              !state.occurrences[index].hasOperationAfter(date)
        else {
            Self.settleCompletionHistory(
                state: state, at: index, date: date,
                boundary: dayBoundary)
            return
        }
        // Freeze the whole definition (repeat conditions and
        // tag name included) as it stands at completion;
        // later definition edits never rewrite this record.
        Self.recordCompletionInState(
            &state, at: index, date: date, boundary: dayBoundary)
        let completedOccurrence = state.occurrences[index]
        let shownDefinition = state.displayDefinition(
            for: completedOccurrence)
        adopt(state)
        save()
        if let shownDefinition {
            DoneHistoryStore.record(
                kind: .task, sourceID: occurrenceID,
                name: EffectiveTaskValues(
                    definition: shownDefinition,
                    occurrence: completedOccurrence).text,
                at: date,
                logicalDay: dayBoundary.operationLogicalDay(
                    at: date))
        }
    }

    /// Whether any pending occurrence belongs to the repeat definition
    /// `originID`, including a remaining task created by pausing.
    func hasPendingOccurrence(forRepeatOriginID originID: UUID) -> Bool {
        let definitionsByID = Dictionary(
            (definitions + deletedDefinitions)
                .map { ($0.id, $0) },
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
        var state = currentState
        guard Self.pauseInState(
            &state, occurrenceID: occurrenceID, at: date,
            boundary: dayBoundary) else { return false }
        adopt(state)
        save()
        return true
    }

    private nonisolated static func pauseInState(_ state: inout State,
                                                 occurrenceID: UUID,
                                                 at rawDate: Date,
                                                 boundary: DayBoundary = .current) -> Bool {
        let date = dateWithSecondsZeroed(rawDate)
        // A later start / completion / skip already moved
        // this occurrence on: an old queued pause creates
        // no remaining task and completes nothing today.
        // (A later start alone already fails the
        // `date >= startedAt` check below; this also
        // covers a later completion or skip that was
        // since reopened.)
        guard let occurrenceIndex = state.occurrences.firstIndex(where: { $0.id == occurrenceID }),
              state.occurrences[occurrenceIndex].status == .pending,
              !state.occurrences[occurrenceIndex]
                  .hasOperationAfter(date),
              let startedAt = optionalDateWithSecondsZeroed(
                  state.occurrences[occurrenceIndex].startedAt),
              date >= startedAt,
              // A pending occurrence left behind by a deleted
              // definition pauses by its frozen definition,
              // like any other pending occurrence.
              let definition = state.displayDefinition(
                  for: state.occurrences[occurrenceIndex]) else {
            return false
        }
        let occurrence = state.occurrences[occurrenceIndex]
        // The remaining task inherits this occurrence's effective
        // values, so an edited name, tag, time, deadline, memo or
        // estimate carries over instead of reverting.
        let effective = EffectiveTaskValues(
            definition: definition, occurrence: occurrence)
        let actual = Int(date.timeIntervalSince(startedAt))
        let estimateSeconds = (effective.estimateMinutes ?? 0) * 60
        let remainingSeconds = max(0, estimateSeconds - actual)
        let remainingMinutes = (remainingSeconds + 59) / 60

        recordCompletionInState(
            &state, at: occurrenceIndex, date: date, paused: true,
            boundary: boundary)

        // The effective memo already includes the extra memo (or
        // replaces it), and the new occurrence starts with no
        // extra memo, so nothing is joined twice.
        let remainingDefinition = TaskDefinition(
            tags: effective.tags,
            text: effective.text,
            memo: effective.memo,
            hour: effective.hour,
            minute: effective.minute,
            repeatKind: .once,
            startDay: occurrence.effectiveDay,
            hasScheduledDate: effective.hasScheduledDate,
            isEnabled: false,
            estimateMinutes: remainingMinutes,
            skipNextIfPendingExists: true,
            originDefinitionID: definition.repeatOriginID,
            photoFileName: definition.photoFileName,
            hasStartTime: effective.storedHasStartTime,
            deadlineKind: effective.storedDeadlineKind,
            deadlineHour: effective.storedDeadlineHour,
            deadlineMinute: effective.storedDeadlineMinute,
            autoExpire: effective.storedDeadlineKind == .none
                ? false : effective.storedAutoExpires,
            shortcutName: effective.shortcutName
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
    func skip(occurrenceID: UUID, at rawDate: Date = Date()) {
        let date = dateWithSecondsZeroed(rawDate)
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }) else { return }
        // A later start / completion / skip already moved
        // this occurrence on (for example completed today
        // after yesterday's queued Watch また今度):
        // settle the old skip on its operation day only
        // and leave today's state as it is.
        guard state.occurrences[index].status == .pending,
              !state.occurrences[index].hasOperationAfter(date)
        else {
            Self.settleRemovalHistory(
                occurrence: state.occurrences[index],
                date: date, boundary: dayBoundary)
            return
        }
        // A dateless or one-off task is only out of
        // today's targets, like a site: it stays
        // pending and returns tomorrow, its scheduled
        // day and deadline unmoved. A repeat
        // occurrence ends as `.skipped` below.
        if let definition = state.displayDefinition(
            for: state.occurrences[index]),
           state.occurrences[index]
               .staysPendingWhenSkipped(
                   definition: definition) {
            state.occurrences[index].skippedAt = date
            state.occurrences[index].startedAt = nil
            state.occurrences[index].actualStartedAt = nil
            state.occurrences[index].actualSeconds = nil
            adopt(state)
            save()
            Self.settleRemovalHistory(
                occurrence: state.occurrences[index],
                date: date, boundary: dayBoundary)
            return
        }
        Self.freezeOccurrence(at: index, in: &state)
        state.occurrences[index].status = .skipped
        state.occurrences[index].skippedAt = date
        state.occurrences[index].finishedLogicalDay =
            dayBoundary.operationLogicalDay(at: date)
        state.occurrences[index].completedAt = nil
        state.occurrences[index].startedAt = nil
        state.occurrences[index].actualStartedAt = nil
        state.occurrences[index].actualSeconds = nil
        adopt(state)
        save()
        // Only the operation day's completion entry goes:
        // another day's 済み for this same occurrence
        // (completed, reopened, skipped on a later day)
        // stays in the history.
        Self.settleRemovalHistory(
            occurrence: state.occurrences[index],
            date: date, boundary: dayBoundary)
    }

    func deleteOccurrence(_ card: TaskCardData) { deleteOccurrence(occurrenceID: card.id) }
    func deleteOccurrence(_ occurrence: TaskOccurrence) { deleteOccurrence(occurrenceID: occurrence.id) }
    func deleteOccurrence(occurrenceID: UUID) {
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }) else { return }
        // Deleting this occurrence ends it at the definition
        // as it stands, so reviving it later shows the same
        // task. The occurrence row itself is kept, which is
        // also what stops generation recreating its day.
        Self.freezeOccurrence(at: index, in: &state)
        state.occurrences[index].status = .deleted
        adopt(state)
        save()
        DoneHistoryStore.removeAll(kind: .task, sourceID: occurrenceID)
    }

    func reopen(_ card: TaskCardData) { reopen(occurrenceID: card.id) }
    func reopen(_ occurrence: TaskOccurrence) { reopen(occurrenceID: occurrence.id) }

    /// Revives a finished (or deleted) occurrence without
    /// changing what it shows.
    ///
    /// When the definition still exists, the occurrence goes
    /// back to following the latest definition, and only the
    /// items whose shown value differs from the latest
    /// definition move into this occurrence's overrides.
    /// That includes reviving after the repeat's end day:
    /// the occurrence itself comes back, the repeat does
    /// not resume (generation still stops at the end day).
    ///
    /// When the definition itself was deleted, the
    /// occurrence revives as a one-off on its frozen
    /// version, shown exactly as before; nothing generates
    /// from it again.
    func reopen(occurrenceID: UUID) {
        reopen(occurrenceID: occurrenceID, operationDate: nil)
    }

    /// Undoing a 済み / また今度 tapped at `rawDate`
    /// (a queued Watch / widget undo): the occurrence is
    /// reopened only when the finish it would undo is
    /// still the current one, judged by the current
    /// `finishedLogicalDay` matching the operation's
    /// logical day under the day boundary. When the
    /// occurrence has since been finished again on a
    /// later day, or a later start / completion / skip
    /// already moved it on, nothing changes and this
    /// returns false, so today's state is never undone
    /// by yesterday's tap. Undoing また今度 on a
    /// task taken out for that day (never finished, so no
    /// `finishedLogicalDay`) matches on the logical day
    /// of its skip mark instead.
    @discardableResult
    func reopen(occurrenceID: UUID, at rawDate: Date) -> Bool {
        reopen(occurrenceID: occurrenceID,
               operationDate: dateWithSecondsZeroed(rawDate))
    }

    @discardableResult
    private func reopen(occurrenceID: UUID,
                        operationDate: Date?) -> Bool {
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }) else { return false }
        if let operationDate {
            // An old undo never revives a deleted or
            // expired occurrence, and never undoes a
            // finish from another logical day.
            guard !state.occurrences[index]
                    .hasOperationAfter(operationDate)
            else { return false }
            switch state.occurrences[index].status {
            case .pending:
                guard let skippedAt = state.occurrences[index]
                        .skippedAt,
                      dayBoundary.isSameLogicalDay(
                          skippedAt, operationDate)
                else { return false }
            case .completed, .skipped:
                guard let finishedLogicalDay =
                        state.occurrences[index]
                            .finishedLogicalDay,
                      Calendar.current.isDate(
                          finishedLogicalDay,
                          inSameDayAs: dayBoundary
                              .operationLogicalDay(
                                  at: operationDate))
                else { return false }
            case .expired, .deleted:
                return false
            }
        }
        // Undoing また今度 on a task that stayed
        // pending only clears that day's mark; the
        // task never finished.
        if state.occurrences[index].status == .pending {
            guard state.occurrences[index].skippedAt != nil
            else { return false }
            state.occurrences[index].skippedAt = nil
            adopt(state)
            save()
            return true
        }
        // The day whose done-history entry this reopen
        // removes, judged before the finish is cleared
        // below. Only that day's entry goes: another
        // day's 済み for this same occurrence stays.
        let finishedDay = state.occurrences[index]
            .finishedLogicalDay
            ?? state.occurrences[index].operatedAt.map {
                dayBoundary.operationLogicalDay(at: $0)
            }
        let occurrence = state.occurrences[index]
        if let latest = state.definitions.first(where: {
            $0.id == occurrence.definitionID
        }) {
            if let shownDefinition = state.displayDefinition(
                for: occurrence) {
                Self.moveShownValuesToOverrides(
                    occurrence: &state.occurrences[index],
                    shownDefinition: shownDefinition,
                    latest: latest)
            }
            state.occurrences[index].frozenVersionID = nil
        } else {
            // Deleted definition: freeze first if this
            // occurrence somehow has no version yet, then
            // keep that version as its one-off definition.
            Self.freezeOccurrence(at: index, in: &state)
        }
        // Back to how it was before finishing: a task that
        // had been started is running again from its actual
        // start, a startless one is simply unfinished. A
        // startless completion registered the same moment
        // as start and end (zero seconds), so only a start
        // strictly before the end was really running. The
        // completion registration goes either way. Judged
        // before the end is cleared below.
        let runningStart: Date?
        if let actualStartedAt = optionalDateWithSecondsZeroed(
                state.occurrences[index].actualStartedAt),
           let completedAt = optionalDateWithSecondsZeroed(
                state.occurrences[index].completedAt),
           actualStartedAt < completedAt,
           state.occurrences[index].pausedCompletion != true {
            runningStart = actualStartedAt
        } else {
            runningStart = nil
        }
        state.occurrences[index].status = .pending
        state.occurrences[index].completedAt = nil
        state.occurrences[index].skippedAt = nil
        state.occurrences[index].expiredAt = nil
        state.occurrences[index].finishedLogicalDay = nil
        state.occurrences[index].startedAt = runningStart
        state.occurrences[index].actualStartedAt = nil
        state.occurrences[index].actualSeconds = nil
        state.occurrences[index].hasFinishedBefore = true
        adopt(state)
        save()
        if let finishedDay {
            DoneHistoryStore.remove(
                kind: .task, sourceID: occurrenceID,
                logicalDay: finishedDay)
        }
        return true
    }

    /// Rewrites an occurrence's overrides so that, following
    /// `latest` from now on, it still shows exactly the
    /// values it showed under `shownDefinition`: an item
    /// equal to the latest definition clears its override
    /// (and follows later edits again), a differing item
    /// keeps its shown value as the override.
    private nonisolated static func moveShownValuesToOverrides(
        occurrence: inout TaskOccurrence,
        shownDefinition: TaskDefinition,
        latest: TaskDefinition
    ) {
        let shown = EffectiveTaskValues(
            definition: shownDefinition, occurrence: occurrence)

        occurrence.overrideText =
            shown.text == latest.text ? nil : shown.text
        occurrence.overrideTags =
            TaskTags.sameCombination(shown.tags, latest.tags)
                ? nil : shown.tags

        if shown.storedHasStartTime == latest.hasStartTimeValue,
           shown.hour == latest.hour,
           shown.minute == latest.minute {
            occurrence.overrideHasStartTime = nil
            occurrence.overrideHour = nil
            occurrence.overrideMinute = nil
        } else {
            occurrence.overrideHasStartTime = shown.storedHasStartTime
            occurrence.overrideHour = shown.hour
            occurrence.overrideMinute = shown.minute
        }

        if shown.estimateMinutes == latest.estimateMinutes {
            occurrence.overrideEstimateSet = nil
            occurrence.overrideEstimateMinutes = nil
        } else {
            occurrence.overrideEstimateSet = true
            occurrence.overrideEstimateMinutes =
                shown.estimateMinutes
        }

        func deadlineValues(
            kind: TaskDeadlineKind, hour: Int?, minute: Int?,
            autoExpires: Bool
        ) -> (TaskDeadlineKind, Int?, Int?, Bool) {
            guard kind == .time else {
                return (kind, nil, nil,
                        kind == .none ? false : autoExpires)
            }
            return (kind, min(max(hour ?? 23, 0), 23),
                    min(max(minute ?? 59, 0), 59), autoExpires)
        }
        let shownDeadline = deadlineValues(
            kind: shown.storedDeadlineKind,
            hour: shown.storedDeadlineHour,
            minute: shown.storedDeadlineMinute,
            autoExpires: shown.storedAutoExpires)
        let latestDeadline = deadlineValues(
            kind: latest.deadlineKind, hour: latest.deadlineHour,
            minute: latest.deadlineMinute,
            autoExpires: latest.autoExpires)
        if shownDeadline == latestDeadline {
            occurrence.overrideDeadlineSet = nil
            occurrence.overrideDeadlineKindRaw = nil
            occurrence.overrideDeadlineHour = nil
            occurrence.overrideDeadlineMinute = nil
            occurrence.overrideAutoExpire = nil
        } else {
            occurrence.overrideDeadlineSet = true
            occurrence.overrideDeadlineKindRaw =
                shownDeadline.0.rawValue
            occurrence.overrideDeadlineHour = shownDeadline.1
            occurrence.overrideDeadlineMinute = shownDeadline.2
            occurrence.overrideAutoExpire = shownDeadline.3
        }

        // Memo: with no override memo, the extra memo is
        // this occurrence's own and stays, as long as the
        // definition memo itself did not change. When it
        // did, the whole shown memo becomes the override so
        // nothing joins or drops.
        let shownMemo = shownDefinition.memo
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let latestMemo = latest.memo
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if occurrence.overrideMemo == nil,
           shownMemo == latestMemo {
            // Keep extraMemo as it is.
        } else if shown.memo == latestMemo {
            occurrence.overrideMemo = nil
            occurrence.extraMemo = ""
        } else {
            occurrence.overrideMemo = shown.memo
            occurrence.extraMemo = ""
        }

        occurrence.overrideShortcutName =
            (shown.shortcutName ?? "") == (latest.shortcutName ?? "")
            ? nil : (shown.shortcutName ?? "")

        if shown.photoFileName == latest.photoFileName {
            occurrence.overridePhotoSet = nil
            occurrence.overridePhotoFileName = nil
        } else {
            occurrence.overridePhotoSet = true
            occurrence.overridePhotoFileName = shown.photoFileName
        }
    }

    /// 「明日にする」: moves only this occurrence (and with it its
    /// deadline) one day later. No limit on how often. A started
    /// occurrence goes back to not-started for tomorrow.
    func postponeToTomorrow(_ card: TaskCardData) {
        postponeToTomorrow(occurrenceID: card.id)
    }

    func postponeToTomorrow(occurrenceID: UUID) {
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }),
              state.occurrences[index].status == .pending,
              let definition = state.displayDefinition(
                  for: state.occurrences[index]),
              state.occurrences[index].hasScheduledDate(
                  definition: definition)
        else { return }
        let calendar = Calendar.current
        state.occurrences[index].postponedToDay = calendar.date(
            byAdding: .day, value: 1,
            to: state.occurrences[index].effectiveDay)
        state.occurrences[index].startedAt = nil
        state.occurrences[index].actualSeconds = nil
        state.occurrences[index].skippedAt = nil
        adopt(state)
        save()
    }

    /// Undoes one 明日にする (widget feedback): moves the
    /// effective day one day back, clearing the move when it
    /// lands on the scheduled day again.
    func undoPostponeToTomorrow(occurrenceID: UUID) {
        var state = currentState
        guard let index = state.occurrences.firstIndex(
            where: { $0.id == occurrenceID }),
              state.occurrences[index].status == .pending,
              let definition = state.displayDefinition(
                  for: state.occurrences[index]),
              state.occurrences[index].hasScheduledDate(
                  definition: definition)
        else { return }
        let calendar = Calendar.current
        guard let previous = calendar.date(
            byAdding: .day, value: -1,
            to: state.occurrences[index].effectiveDay)
        else { return }
        state.occurrences[index].postponedToDay =
            previous == calendar.startOfDay(
                for: state.occurrences[index].scheduledDay)
            ? nil : previous
        adopt(state)
        save()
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

    /// Saves 「今回分を編集」 for one occurrence. An item equal to
    /// the definition value clears its override, so the occurrence
    /// follows later definition edits again; only differing items
    /// are stored as overrides. The comparison base is the
    /// definition this occurrence is shown with: the latest
    /// definition while pending, its frozen version once
    /// finished or left behind by a deleted definition, so
    /// editing a past occurrence changes only its overrides
    /// and never the latest definition.
    /// Applies one occurrence edit and returns the saved card,
    /// so an editor moving between tasks can show the saved
    /// values when it comes back instead of its opening copy.
    @discardableResult
    func applyOccurrenceEdit(cardID: UUID, text: String,
                             tags: [String],
                             hasStartTime: Bool, hour: Int, minute: Int,
                             estimateMinutes: Int?,
                             deadlineKind: TaskDeadlineKind,
                             deadlineHour: Int?, deadlineMinute: Int?,
                             autoExpire: Bool, memo: String,
                             shortcutName: String,
                             effectiveDay: Date? = nil)
        -> TaskCardData? {
        guard let index = occurrences.firstIndex(where: { $0.id == cardID }),
              let definition = currentState.displayDefinition(
                  for: occurrences[index])
        else { return nil }
        var occurrence = occurrences[index]

        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name cannot be shown, so it falls back to the
        // definition name (the editor also blocks saving it).
        let newText = trimmedText.isEmpty ? definition.text : trimmedText
        occurrence.overrideText = newText == definition.text ? nil : newText

        let newTags = TaskTags.normalized(tags)
        occurrence.overrideTags =
            TaskTags.sameCombination(newTags, definition.tags)
                ? nil : newTags
        for name in newTags {
            tagKinds[name] = .task
        }

        let newHour = min(max(hour, 0), 23)
        let newMinute = min(max(minute, 0), 59)
        if hasStartTime == definition.hasStartTimeValue,
           newHour == definition.hour, newMinute == definition.minute {
            occurrence.overrideHasStartTime = nil
            occurrence.overrideHour = nil
            occurrence.overrideMinute = nil
        } else {
            occurrence.overrideHasStartTime = hasStartTime
            occurrence.overrideHour = newHour
            occurrence.overrideMinute = newMinute
        }

        let newEstimate = estimateMinutes.map { min(max($0, 0), 1440) }
        if newEstimate == definition.estimateMinutes {
            occurrence.overrideEstimateSet = nil
            occurrence.overrideEstimateMinutes = nil
        } else {
            occurrence.overrideEstimateSet = true
            occurrence.overrideEstimateMinutes = newEstimate
        }

        let newDeadlineHour = deadlineKind == .time
            ? min(max(deadlineHour ?? 23, 0), 23) : nil
        let newDeadlineMinute = deadlineKind == .time
            ? min(max(deadlineMinute ?? 59, 0), 59) : nil
        let newAutoExpire = deadlineKind == .none ? false : autoExpire
        let definitionDeadlineHour = definition.deadlineKind == .time
            ? min(max(definition.deadlineHour ?? 23, 0), 23) : nil
        let definitionDeadlineMinute = definition.deadlineKind == .time
            ? min(max(definition.deadlineMinute ?? 59, 0), 59) : nil
        let definitionAutoExpire = definition.deadlineKind == .none
            ? false : definition.autoExpires
        if deadlineKind == definition.deadlineKind,
           newDeadlineHour == definitionDeadlineHour,
           newDeadlineMinute == definitionDeadlineMinute,
           newAutoExpire == definitionAutoExpire {
            occurrence.overrideDeadlineSet = nil
            occurrence.overrideDeadlineKindRaw = nil
            occurrence.overrideDeadlineHour = nil
            occurrence.overrideDeadlineMinute = nil
            occurrence.overrideAutoExpire = nil
        } else {
            occurrence.overrideDeadlineSet = true
            occurrence.overrideDeadlineKindRaw = deadlineKind.rawValue
            occurrence.overrideDeadlineHour = newDeadlineHour
            occurrence.overrideDeadlineMinute = newDeadlineMinute
            occurrence.overrideAutoExpire = newAutoExpire
        }

        let newMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        let definitionMemo = definition.memo
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if newMemo == definitionMemo {
            occurrence.overrideMemo = nil
            occurrence.extraMemo = ""
        } else if occurrence.overrideMemo == nil,
                  newMemo == EffectiveTaskValues(
                      definition: definition, occurrence: occurrence).memo {
            // Unchanged definition memo plus extra memo: keep the
            // extra memo as it is instead of freezing the joined
            // text into an override.
        } else {
            occurrence.overrideMemo = newMemo
            // The override memo replaces the whole memo, so the
            // extra memo is cleared to avoid showing it twice.
            occurrence.extraMemo = ""
        }

        let newShortcutName = shortcutName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Equal to the definition clears the override; an
        // empty value against a definition shortcut is a
        // real override (no shortcut this time).
        occurrence.overrideShortcutName =
            newShortcutName == (definition.shortcutName ?? "")
            ? nil : newShortcutName

        let wasDateless = !occurrence.hasScheduledDate(
            definition: definition)
        if let effectiveDay {
            // The date of this occurrence only. The scheduled
            // day stays as the occurrence's identity, so repeat
            // generation never recreates the original day, and
            // a pending occurrence moved to a future day keeps
            // blocking the next scheduled occurrence while
            // 「未完了が残っていたら次回分を作らない」 is on.
            // Moving it back to its scheduled day clears the
            // move. A started occurrence moved to another day
            // goes back to not-started, like 「明日にする」;
            // entering a date on a dateless occurrence keeps
            // its started / paused state.
            // The editor's date and start time are an actual
            // date and time; the occurrence belongs to the
            // logical day they fall in under the day boundary.
            let calendarDay = Calendar.current.startOfDay(
                for: effectiveDay)
            occurrence.actualCalendarDay = calendarDay
            occurrence.skippedAt = occurrence.status == .pending
                ? nil : occurrence.skippedAt
            if definition.repeatKind == .once {
                occurrence.overrideHasScheduledDate = nil
            } else if occurrence.overrideHasScheduledDate == false {
                occurrence.overrideHasScheduledDate = true
            }
            let newDay = dayBoundary.logicalDay(
                calendarDay: calendarDay, hasStartTime: hasStartTime,
                hour: newHour, minute: newMinute)
            let oldDay = occurrence.effectiveDay
            if newDay != oldDay || wasDateless {
                if definition.repeatKind == .once {
                    // A one-off task is one independent
                    // occurrence: move the occurrence itself
                    // and keep its definition date (the actual
                    // calendar date) in step, so generation
                    // never recreates the old date. A finished
                    // or frozen occurrence moves only itself:
                    // editing the past must not move the
                    // latest definition.
                    occurrence.scheduledDay = newDay
                    occurrence.postponedToDay = nil
                    if occurrence.status == .pending,
                       occurrence.frozenVersionID == nil,
                       let definitionIndex = definitions.firstIndex(
                        where: { $0.id == definition.id }) {
                        definitions[definitionIndex].startDay = calendarDay
                        definitions[definitionIndex]
                            .hasScheduledDate = true
                    }
                } else {
                    occurrence.postponedToDay =
                        newDay == Calendar.current.startOfDay(
                            for: occurrence.scheduledDay) ? nil : newDay
                }
                if !wasDateless, newDay != oldDay {
                    occurrence.startedAt = nil
                    occurrence.actualSeconds = nil
                }
            }
        } else {
            // Clearing the date: the occurrence stays linked
            // to its repeat (or its one-off definition), keeps
            // its started / paused state, and from now on
            // stays in the normal list until done. Its
            // scheduled day remains only as its identity.
            occurrence.postponedToDay = nil
            occurrence.actualCalendarDay = nil
            if definition.repeatKind == .once {
                occurrence.overrideHasScheduledDate = nil
                if occurrence.status == .pending,
                   occurrence.frozenVersionID == nil,
                   let definitionIndex = definitions.firstIndex(
                    where: { $0.id == definition.id }) {
                    definitions[definitionIndex]
                        .hasScheduledDate = false
                }
            } else {
                occurrence.overrideHasScheduledDate = false
            }
        }
        occurrences[index] = occurrence
        save()
        if occurrence.status == .completed {
            DoneHistoryStore.rename(
                kind: .task, sourceID: cardID, name: newText)
        }
        return currentState.card(for: occurrence)
    }

    /// Saves edited actual start/end for one
    /// occurrence, from the occurrence editor's 実績
    /// section. A pending occurrence that gained or
    /// moved its start lands in the same running
    /// state as a start tap, through applyStart; the
    /// earliest-start guard of a start tap does not
    /// apply, because this is an explicit correction.
    /// A completed occurrence edits its recorded
    /// start/end, the duration is recalculated, and
    /// the finished logical day and done-history
    /// entry follow the corrected end. Clearing the
    /// end lands where reopening lands: running
    /// from the kept start, unstarted when both are
    /// cleared. Skipped and
    /// expired occurrences are not touched here:
    /// whether entering a start revives them is not
    /// decided, and the editor does not offer it.
    func applyActualTimingEdit(cardID: UUID,
                               actualStartedAt rawActualStartedAt: Date?,
                               completedAt rawCompletedAt: Date?) {
        let actualStartedAt =
            optionalDateWithSecondsZeroed(rawActualStartedAt)
        let completedAt =
            optionalDateWithSecondsZeroed(rawCompletedAt)
        guard let index = occurrences.firstIndex(
            where: { $0.id == cardID }) else { return }
        var occurrence = occurrences[index]
        switch occurrence.status {
        case .pending:
            if let completedAt {
                // An end entered while unfinished
                // completes the occurrence at that
                // end, with the entered start as
                // the actual start.
                occurrence.status = .completed
                occurrence.actualStartedAt =
                    actualStartedAt
                occurrence.completedAt = completedAt
                occurrence.actualSeconds =
                    editedActualSeconds(
                        startedAt: actualStartedAt,
                        completedAt: completedAt)
                occurrence.finishedLogicalDay =
                    DayBoundary.operationLogicalDay(
                        at: completedAt)
                occurrence.skippedAt = nil
                occurrence.startedAt = nil
                occurrences[index] = occurrence
                save()
                if let definition = currentState
                    .displayDefinition(for: occurrence) {
                    DoneHistoryStore.record(
                        kind: .task, sourceID: cardID,
                        name: EffectiveTaskValues(
                            definition: definition,
                            occurrence: occurrence).text,
                        at: completedAt)
                }
                return
            }
            if let actualStartedAt {
                occurrence.applyStart(at: actualStartedAt)
            } else {
                // The running start was cleared in
                // the editor: back to unstarted.
                occurrence.startedAt = nil
                occurrence.actualStartedAt = nil
                occurrence.actualSeconds = nil
            }
            occurrences[index] = occurrence
            save()
        case .completed:
            if completedAt == nil {
                // The end was cleared in the editor:
                // back to running from the kept
                // start, or unstarted when both were
                // cleared. The same landing as
                // reopening a completed occurrence,
                // except the kept start runs even
                // when it equalled the old end,
                // because keeping it was explicit.
                occurrence.status = .pending
                occurrence.completedAt = nil
                occurrence.skippedAt = nil
                occurrence.expiredAt = nil
                occurrence.finishedLogicalDay = nil
                occurrence.startedAt = actualStartedAt
                occurrence.actualStartedAt = nil
                occurrence.actualSeconds = nil
                occurrence.hasFinishedBefore = true
                occurrences[index] = occurrence
                save()
                DoneHistoryStore.removeAll(
                    kind: .task, sourceID: cardID)
                return
            }
            let oldEnd = occurrence.completedAt
            let oldDay = occurrence.finishedLogicalDay
                ?? oldEnd.map {
                    DayBoundary.operationLogicalDay(at: $0)
                }
            occurrence.actualStartedAt = actualStartedAt
            occurrence.completedAt = completedAt
            occurrence.actualSeconds = editedActualSeconds(
                startedAt: actualStartedAt,
                completedAt: completedAt)
            occurrence.finishedLogicalDay = completedAt.map {
                DayBoundary.operationLogicalDay(at: $0)
            }
            occurrences[index] = occurrence
            save()
            if completedAt != oldEnd, let completedAt {
                if let oldDay {
                    DoneHistoryStore.remove(
                        kind: .task, sourceID: cardID,
                        logicalDay: oldDay)
                }
                if let definition = currentState
                    .displayDefinition(for: occurrence) {
                    DoneHistoryStore.record(
                        kind: .task, sourceID: cardID,
                        name: EffectiveTaskValues(
                            definition: definition,
                            occurrence: occurrence).text,
                        at: completedAt)
                }
            }
        case .skipped, .expired, .deleted:
            return
        }
    }

    /// 「繰り返し設定に戻す」: drops every override of one
    /// occurrence, including its extra memo, back to the
    /// definition it is shown with (the latest definition,
    /// or its frozen version when finished / left behind).
    func clearOccurrenceOverrides(cardID: UUID) {
        guard let index = occurrences.firstIndex(where: { $0.id == cardID })
        else { return }
        occurrences[index].clearOverrides()
        occurrences[index].extraMemo = ""
        save()
    }

    private func updateOccurrence(id: UUID, _ change: (inout TaskOccurrence) -> Void) {
        guard let index = occurrences.firstIndex(where: { $0.id == id }) else { return }
        change(&occurrences[index])
        save()
    }
}

// MARK: - Row / card views

func taskScheduleText(for card: TaskCardData) -> String {
    // No date, no date label: the row shows nothing here.
    guard card.effective.hasScheduledDate else { return "" }
    let calendar = Calendar.current
    let scheduledDay = card.occurrence.effectiveDay
    let logicalToday = DayBoundary.current.logicalDate(for: Date())
    var parts: [String] = []
    if scheduledDay == logicalToday {
        parts.append("今日")
    } else {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = calendar.component(.year, from: scheduledDay)
            == calendar.component(.year, from: logicalToday) ? "M/d" : "yyyy/M/d"
        let dayText = formatter.string(from: scheduledDay)
        parts.append(scheduledDay < logicalToday ? "\(dayText)分" : dayText)
    }
    if card.effective.hasStartTime {
        parts.append(card.effective.timeText)
    }
    if let deadlineText = card.effective.deadlineText {
        parts.append(deadlineText)
    }
    return parts.joined(separator: " ")
}

/// The shared timing line's values for this task. A
/// finished task shows its actual start and end; the
/// scheduled start only judges the late colour (the
/// schedule line above already carries its text).
func taskTimingLine(for card: TaskCardData) -> TimingLineValues {
    TimingLineValues(
        scheduledStart: card.effective.scheduledStartDate(
            effectiveDay: card.occurrence.effectiveDay,
            boundary: .current),
        estimateMinutes: card.effective.estimateMinutes,
        lastActualSeconds: card.definition.lastActualSeconds,
        runningStartedAt: card.isPending
            ? card.occurrence.startedAt : nil,
        actualStartedAt: card.isCompleted
            ? card.occurrence.actualStartedAt : nil,
        completedAt: card.isCompleted
            ? card.occurrence.completedAt : nil,
        actualSeconds: card.isCompleted
            ? card.occurrence.actualSeconds : nil)
}

/// Icon-only status mark, the same shape as the site
/// rows: a text label squeezed beside the title wraps
/// one character per line and makes the row taller
/// (「また今度」 taller than 「完了」).
private struct TaskStatusMark: View {
    let values: TaskRowDisplayValues

    var body: some View {
        if values.isCompleted {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("完了")
        } else if values.isSkipped {
            Image(systemName: "moon.fill")
                .foregroundStyle(.indigo)
                .accessibilityLabel(SkipActionWording.title)
        } else if values.isExpired {
            Image(systemName: "clock.badge.xmark")
                .foregroundStyle(.red)
                .accessibilityLabel("期限切れ")
        }
    }
}

struct TaskRow: View, Equatable {
    @Environment(\.themePalette) private var palette
    let values: TaskRowDisplayValues
    var isSimple: Bool = false
    var tagColors: [String: String] = [:]
    /// Play/pause icon colour while overdue; nil keeps the
    /// usual teal/orange.
    var overdueIconColor: Color? = nil
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var onPause: (() -> Void)? = nil
    var counters: ListMeasurementCounters? = nil

    static func == (lhs: TaskRow, rhs: TaskRow) -> Bool {
        lhs.values == rhs.values
            && lhs.isSimple == rhs.isSimple
            && lhs.tagColors == rhs.tagColors
            && lhs.overdueIconColor == rhs.overdueIconColor
            && (lhs.onStart == nil) == (rhs.onStart == nil)
            && (lhs.onComplete == nil)
                == (rhs.onComplete == nil)
            && (lhs.onPause == nil) == (rhs.onPause == nil)
    }

    var body: some View {
        counters?.taskRowBodyCount += 1
        return HStack(spacing: 12) {
            if values.photoFileName != nil {
                TaskPhotoView(fileName: values.photoFileName,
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
                    Text(values.text)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.text)
                        .completedNameStrikethrough(values.isCompleted)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TaskStatusMark(values: values)
                        .font(.caption)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    TagNamesText(tags: values.tags, tagColors: tagColors)
                    if let scheduleText = values.scheduleText {
                        Text(scheduleText)
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                            .lineLimit(1)
                    }
                }
                if !isSimple, !values.displayMemo.isEmpty {
                    Text(values.displayMemo)
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TimingLineView(
                    segments: values.timingSegments,
                    secondary: palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if values.isPending, !values.isStarted, let onStart {
                Button { onStart() } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(overdueIconColor ?? .teal)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(values.text)を開始")
            } else if values.isPending, values.isStarted {
                if let onPause {
                    Button { onPause() } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.title3)
                            .foregroundStyle(overdueIconColor ?? .orange)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(values.text)を一時停止")
                }
                if let onComplete {
                    Button { onComplete() } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(values.text)を完了")
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, isSimple ? 1 : 3)
        .opacity(values.isPending && !values.isSkipped ? 1 : 0.5)
    }
}

struct TaskCard: View, Equatable {
    @Environment(\.themePalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Card minimum height, growing with the text size so
    /// larger text gets a taller card instead of more
    /// truncation. At the standard size this is 132, as
    /// before.
    @ScaledMetric(relativeTo: .headline)
    private var cardMinHeight: CGFloat = 132
    private var isLargerText: Bool {
        dynamicTypeSize.isLargerThanStandard
    }
    let values: TaskRowDisplayValues
    var tagColors: [String: String] = [:]
    /// Play/pause icon colour while overdue; nil keeps the
    /// usual teal/orange.
    var overdueIconColor: Color? = nil
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var onPause: (() -> Void)? = nil
    var counters: ListMeasurementCounters? = nil

    static func == (lhs: TaskCard, rhs: TaskCard) -> Bool {
        lhs.values == rhs.values
            && lhs.tagColors == rhs.tagColors
            && lhs.overdueIconColor == rhs.overdueIconColor
            && (lhs.onStart == nil) == (rhs.onStart == nil)
            && (lhs.onComplete == nil)
                == (rhs.onComplete == nil)
            && (lhs.onPause == nil) == (rhs.onPause == nil)
    }

    var body: some View {
        counters?.taskRowBodyCount += 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checklist")
                    .font(.title3)
                    .foregroundStyle(.teal)
                Spacer()
                if values.isPending, !values.isStarted, let onStart {
                    Button { onStart() } label: {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(overdueIconColor ?? .teal)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(values.text)を開始")
                } else if values.isPending, values.isStarted {
                    if let onPause {
                        Button { onPause() } label: {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(overdueIconColor ?? .orange)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(values.text)を一時停止")
                    }
                    if let onComplete {
                        Button { onComplete() } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(values.text)を完了")
                    }
                }
                TaskStatusMark(values: values)
                    .font(.caption)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
            }
            if values.photoFileName != nil {
                TaskPhotoView(fileName: values.photoFileName,
                              width: nil, height: 84, cornerRadius: 12)
            }
            Text(values.text)
                .font(.headline)
                .foregroundStyle(palette.text)
                .completedNameStrikethrough(values.isCompleted)
                .multilineTextAlignment(.leading)
                .lineLimit(isLargerText ? nil : 3)
            Spacer(minLength: 0)
            TagNamesText(tags: values.tags, tagColors: tagColors)
            if !values.displayMemo.isEmpty {
                Text(values.displayMemo)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(isLargerText ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let scheduleText = values.scheduleText {
                Text(scheduleText)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            TimingLineView(
                segments: values.timingSegments,
                secondary: palette.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: cardMinHeight,
               alignment: .leading)
        .padding(14)
        .background(palette.card.opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: Color.brown.opacity(0.15), radius: 4, y: 2)
        .opacity(values.isPending && !values.isSkipped ? 1 : 0.5)
    }
}

/// The × that empties an optional row again, shared by
/// every blank-able row below.
private struct OptionalRowClearButton: View {
    let label: String
    let clear: () -> Void

    var body: some View {
        Button {
            clear()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(label)を消す")
    }
}

/// The empty field of an optional row: tapping it fills
/// the row with the value it already holds, to choose
/// from there. No wording for the blank state is shown.
private struct OptionalRowEmptyField: View {
    let label: String
    let fill: () -> Void

    var body: some View {
        Button {
            fill()
        } label: {
            Text("")
                .frame(minWidth: 110, minHeight: 28)
                .background(
                    Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label)を選ぶ")
    }
}

/// A date (or time) row that can be blank, shared by the
/// definition editor, the template editor and the
/// occurrence editor: a picker with a clear button, or
/// an empty field that tapping fills with the value the
/// row holds (today, or the current time, for a new
/// simple task) to choose from there. Clearing keeps
/// that value, so tapping again brings it back.
struct OptionalTaskDateRow: View {
    let label: String
    @Binding var hasDate: Bool
    @Binding var day: Date
    var displayedComponents: DatePickerComponents = .date

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            if hasDate {
                DatePicker("", selection: $day,
                           displayedComponents:
                               displayedComponents)
                    .labelsHidden()
                OptionalRowClearButton(label: label) {
                    hasDate = false
                }
            } else {
                OptionalRowEmptyField(label: label) {
                    hasDate = true
                }
            }
        }
    }
}

/// The 目安時間 row that can be blank, in the same
/// shape as OptionalTaskDateRow: the shared duration
/// field with a clear button, or an empty field that
/// tapping fills with the minutes the row holds (the
/// new-task default for a simple task).
struct OptionalTaskEstimateRow: View {
    @Binding var hasEstimate: Bool
    @Binding var estimateMinutes: Int

    var body: some View {
        if hasEstimate {
            HStack(spacing: 8) {
                MinutesDurationField(
                    title: "目安時間",
                    minutes: $estimateMinutes,
                    range: 0...1440)
                OptionalRowClearButton(label: "目安時間") {
                    hasEstimate = false
                }
            }
        } else {
            HStack {
                Text("目安時間")
                Spacer()
                OptionalRowEmptyField(label: "目安時間") {
                    hasEstimate = true
                }
            }
        }
    }
}

/// The repeat rows shared by the task editor and the reminder
/// editor: kind, the parameters that kind needs, and the
/// normal-day shift. Start and end day rows can be left to the
/// caller (the task editor places them with its own time and
/// repeat-switch rows); the reminder editor shows them here.
struct RepeatScheduleEditorView: View {
    @Binding var schedule: RepeatSchedule
    var showsStartDay = true
    var showsEndDay = true
    var onKindChange: ((TaskRepeatKind) -> Void)? = nil

    /// The picker rows are the shared repeat choices,
    /// with the current choice kept as its own row when
    /// it names a deleted or unknown style.
    private var kindOptions: [TaskRepeatOption] {
        TaskRepeatOption.options(current: currentKindOption)
    }

    private var currentKindOption: TaskRepeatOption {
        let styleID = schedule.kind.isDayStyleKind
            ? schedule.styleID : nil
        return TaskRepeatOption(
            kind: schedule.kind, styleID: styleID,
            label: TaskRepeatOption.label(
                kind: schedule.kind,
                styleName: taskDayStyleName(styleID: styleID)))
    }

    private var kindSelectionBinding:
        Binding<TaskRepeatOption> {
        Binding(
            get: { currentKindOption },
            set: { option in
                schedule.kind = option.kind
                if option.kind.isDayStyleKind {
                    schedule.styleID = option.styleID
                }
            })
    }

    /// The 過ごし方 name the monthly rows speak of: the
    /// named style's registered name, 通常の日 and
    /// 休みの日 included.
    private var monthlyStyleName: String {
        taskDayStyleName(styleID: schedule.styleID)
            ?? "過ごし方"
    }

    private var yearMonthBinding: Binding<Int> {
        Binding(get: { schedule.yearMonthValue },
                set: { schedule.yearMonth = $0 })
    }

    private var shiftBinding: Binding<TaskNormalDayShift> {
        Binding(
            get: { schedule.normalDayShift },
            set: {
                schedule.normalDayShiftRaw = $0 == .none
                    ? nil : $0.rawValue
            })
    }

    private var hasEndDayBinding: Binding<Bool> {
        Binding(
            get: { schedule.endDay != nil },
            set: { schedule.endDay = $0 ? schedule.startDay : nil })
    }

    private var endDayBinding: Binding<Date> {
        Binding(get: { schedule.endDay ?? schedule.startDay },
                set: { schedule.endDay = $0 })
    }

    var body: some View {
        Group {
            if showsStartDay {
                DatePicker(schedule.kind == .once ? "予定日" : "開始日",
                           selection: $schedule.startDay,
                           displayedComponents: .date)
            }
            Picker("繰り返し", selection: kindSelectionBinding) {
                ForEach(kindOptions) { option in
                    Text(option.label).tag(option)
                }
            }
            .onChange(of: schedule.kind) { _, kind in
                schedule.normalizeAfterKindChange()
                onKindChange?(kind)
            }
            if schedule.kind == .dayStyle {
                Text("過ごし方は、土日・祝日と設定→動作→基本動作で登録した期間で決まります。平日・土日は曜日のみです。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if schedule.kind == .weekly {
                weekdayPicker
            }
            if schedule.kind == .monthly {
                Stepper(schedule.intervalValue > 1
                            ? "\(schedule.intervalValue)か月ごと\(schedule.monthDay)日"
                            : "毎月\(schedule.monthDay)日",
                        value: $schedule.monthDay, in: 1...31)
            }
            if schedule.kind == .monthlyWeekday {
                Picker("何回目の曜日", selection: $schedule.monthDay) {
                    Text("第一").tag(1)
                    Text("第二").tag(2)
                    Text("第三").tag(3)
                    Text("第四").tag(4)
                    Text("最終").tag(5)
                }
                singleWeekdayPicker
            }
            if schedule.kind == .monthlyDayStyle {
                Stepper(schedule.intervalValue > 1
                            ? "\(schedule.intervalValue)か月ごと\(monthlyStyleName)の\(schedule.monthDay)日目"
                            : "\(monthlyStyleName)の\(schedule.monthDay)日目",
                        value: $schedule.monthDay, in: 1...31)
                Text("過ごし方は、土日・祝日と設定→動作→基本動作で登録した期間で決まります。その月にその日目がない月は出ません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if schedule.kind == .monthlyLastDayStyle {
                Text("過ごし方は、土日・祝日と設定→動作→基本動作で登録した期間で決まります。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if schedule.kind == .yearly {
                Picker("月", selection: yearMonthBinding) {
                    ForEach(1...12, id: \.self) { month in
                        Text("\(month)月").tag(month)
                    }
                }
                Stepper("\(schedule.monthDay)日",
                        value: $schedule.monthDay, in: 1...31)
                Stepper(schedule.intervalValue > 1
                            ? "\(schedule.intervalValue)年ごと"
                            : "毎年",
                        value: $schedule.intervalValue, in: 1...10)
                Text("その月にその日がない年は、月の最後の日に出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if schedule.kind == .everyDays {
                Stepper("\(schedule.intervalValue)日ごと",
                        value: $schedule.intervalValue, in: 1...365)
            }
            if schedule.kind == .everyWeeks {
                Stepper("\(schedule.intervalValue)週間ごと",
                        value: $schedule.intervalValue, in: 1...52)
            }
            if schedule.kind.isMonthlyKind {
                Stepper(schedule.intervalValue > 1
                            ? "\(schedule.intervalValue)か月ごと"
                            : "毎月",
                        value: $schedule.intervalValue, in: 1...24)
                if schedule.intervalValue > 1 {
                    Text("開始日の月を基準に、\(schedule.intervalValue)か月ごとに数えます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if TaskNormalDayShift.isOffered(for: schedule.kind) {
                Picker("通常の日でない場合", selection: shiftBinding) {
                    ForEach(TaskNormalDayShift.allCases) { shift in
                        Text(shift.label).tag(shift)
                    }
                }
            }
            if showsEndDay, schedule.kind != .once {
                Toggle("終了日を指定", isOn: hasEndDayBinding)
                if schedule.endDay != nil {
                    DatePicker("終了日", selection: endDayBinding,
                               displayedComponents: .date)
                }
            }
        }
    }

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { weekday in
                let isSelected = schedule.weekdays.contains(weekday)
                Button {
                    if isSelected {
                        schedule.weekdays.removeAll { $0 == weekday }
                    } else {
                        schedule.weekdays.append(weekday)
                        schedule.weekdays.sort()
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

    /// One weekday only, for 毎月第○曜日.
    private var singleWeekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { weekday in
                let isSelected = schedule.weekdays == [weekday]
                Button {
                    schedule.weekdays = [weekday]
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
}

// MARK: - Shared template saving / create menu

/// The one 「テンプレートに保存」 alert, shared by every
/// surface that offers it (the definition list, the
/// occurrence detail, ...). Setting `definition` presents
/// the alert with the name starting from the definition's
/// text; 保存 hands the entered name and the definition to
/// `onSave`, and either button clears `definition`.
private struct TaskTemplateSaveAlertModifier: ViewModifier {
    @Binding var definition: TaskDefinition?
    let onSave: ((String, TaskDefinition) -> Void)?

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("テンプレートに保存", isPresented: Binding(
                get: { definition != nil },
                set: { if !$0 { definition = nil } }
            )) {
                TextField("テンプレート名", text: $name)
                Button("キャンセル", role: .cancel) {
                    definition = nil
                }
                Button("保存") {
                    if let definition {
                        onSave?(name, definition)
                    }
                    definition = nil
                }
            } message: {
                Text("タグ・繰り返し・開始時刻・目安時間・メモ・写真を保存します。")
            }
            .onChange(of: definition, initial: true) { _, newValue in
                if let newValue {
                    name = newValue.text
                }
            }
    }
}

extension View {
    /// Presents the shared 「テンプレートに保存」 alert
    /// whenever `definition` is set. See
    /// `TaskTemplateSaveAlertModifier`.
    func taskTemplateSaveAlert(
        definition: Binding<TaskDefinition?>,
        onSave: ((String, TaskDefinition) -> Void)?
    ) -> some View {
        modifier(TaskTemplateSaveAlertModifier(
            definition: definition, onSave: onSave))
    }
}

/// The one name judgement for making a task by reusing
/// an existing one: a one-off task is reused into a new
/// task, a repeating task into one more occurrence.
/// Every button and screen title for this route reads
/// these, so the wording never splits by surface.
func taskReuseButtonTitle(repeatKind: TaskRepeatKind) -> String {
    repeatKind == .once
        ? "流用して新規タスクを作成"
        : "流用して1回分を作成"
}

func taskReuseScreenTitle(repeatKind: TaskRepeatKind) -> String {
    repeatKind == .once
        ? "流用して作成"
        : "流用して1回分を作成"
}

/// The long-press reuse / 「テンプレートに保存」
/// buttons, shared by the past and future rows (and the
/// template button of a definition row). Each button is
/// shown only when its route exists, so a surface with
/// only one of the two still offers that one.
@ViewBuilder
func taskCreateAndTemplateMenuButtons(
    showCreate: Bool,
    showTemplate: Bool,
    repeatKind: TaskRepeatKind = .once,
    onCreateNewTask: @escaping () -> Void,
    onSaveTemplate: @escaping () -> Void
) -> some View {
    if showCreate {
        Button {
            onCreateNewTask()
        } label: {
            Label(taskReuseButtonTitle(repeatKind: repeatKind),
                  systemImage: "plus.circle")
        }
    }
    if showTemplate {
        Button {
            onSaveTemplate()
        } label: {
            Label("テンプレートに保存", systemImage: "doc.on.doc")
        }
    }
}

// MARK: - Definition edit view

/// 「よく使う組み合わせ」: a named combination of the three
/// existing settings (deadline, automatic expiry, and
/// whether a pending occurrence blocks the next one). It is
/// never stored itself; choosing one only switches those
/// three fields in the editor, and they stay editable
/// afterwards. A combination matching none of these is
/// shown as カスタム.
private enum TaskCombinationPreset: String, CaseIterable, Identifiable {
    case endThatDay
    case keepUntilDone
    case keepOverdue
    case createEveryTime

    var id: String { rawValue }

    var label: String {
        switch self {
        case .endThatDay: return "その日で終わらせる"
        case .keepUntilDone: return "終わるまで残す"
        case .keepOverdue: return "超過表示で残す"
        case .createEveryTime: return "毎回作って残す"
        }
    }

    var deadlineKind: TaskDeadlineKind {
        switch self {
        case .keepUntilDone: return .none
        case .endThatDay, .keepOverdue, .createEveryTime:
            return .endOfDay
        }
    }

    var autoExpire: Bool { self == .endThatDay }

    var skipNextIfPendingExists: Bool { self != .createEveryTime }
}

/// The one tag-chip selection every editor shares
/// (site, task definition, template, this-occurrence
/// and umbrella-task settings): chips in at most two
/// rows inside a horizontal scroll, filling the left
/// column top to bottom before the next column, with
/// a new-tag field under them. Nothing is fixed in
/// height, so larger text grows the two rows instead
/// of clipping them. Selecting nothing is タグなし.
/// A name typed in the field but not yet added is
/// the caller's to include on save, through
/// `pendingTagName`.
struct TagChipSelectionView: View {
    /// Tag names offered, in tag-list order. Selected
    /// names outside the list (a deleted tag still on
    /// the entry, a name just added) follow in the
    /// order they were selected.
    let options: [String]
    @Binding var selected: Set<String>
    @Binding var newTag: String
    /// Off where a brand-new tag cannot be registered
    /// from that screen (the umbrella settings).
    var showsNewTagField = true

    static func pendingTagName(_ text: String) -> String? {
        let name = text.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "すべて", name != "なし"
        else { return nil }
        return name
    }

    private var shownOptions: [String] {
        var result: [String] = []
        for name in options {
            let trimmed = name.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !result.contains(trimmed) {
                result.append(trimmed)
            }
        }
        for name in selected.sorted()
        where !result.contains(name) {
            result.append(name)
        }
        return result
    }

    var body: some View {
        if !shownOptions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(
                        Array(stride(
                            from: 0, to: shownOptions.count,
                            by: 2)),
                        id: \.self
                    ) { columnStart in
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(
                                shownOptions[
                                    columnStart..<min(
                                        columnStart + 2,
                                        shownOptions.count)],
                                id: \.self
                            ) { name in
                                chip(name)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        if showsNewTagField {
        HStack {
            TextField("新しいタグ", text: $newTag)
            Button("追加") {
                if let name = Self.pendingTagName(newTag) {
                    selected.insert(name)
                }
                newTag = ""
            }
            .disabled(Self.pendingTagName(newTag) == nil)
        }
        }
    }

    private func chip(_ name: String) -> some View {
        let isSelected = selected.contains(name)
        return Button {
            if isSelected {
                selected.remove(name)
            } else {
                selected.insert(name)
            }
        } label: {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                }
                Text(name)
            }
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .teal : .gray)
        .accessibilityAddTraits(
            isSelected ? [.isSelected] : [])
    }
}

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
    /// 「タスクを作成」 for an existing repeat: saves the
    /// repeat edits first, then hands the saved definition to
    /// the caller, which opens the creation screen with that
    /// content. Nil for template editing and new tasks, where
    /// the button is not shown.
    private let onCreateTask: ((TaskDefinition) -> Void)?
    /// 「繰り返しタスクを送る」 save: like `onSave`, but
    /// the completion hands back the definition as
    /// actually saved (nil when saving failed) once any
    /// confirmation the save needs has been answered, so
    /// the share sheet only opens after the save. Nil
    /// falls back to `onSave` and completes at once.
    private let onSaveForSend:
        ((TaskDefinition,
          @escaping (TaskDefinition?) -> Void) -> Void)?
    /// True when this screen is the confirmation screen for a task
    /// added from a link or Shortcut: same fields, add title.
    private let isConfirmation: Bool
    /// Shown at the top when opened from a completed task:
    /// the editor shows the latest repeat settings, and
    /// saving does not rewrite the completed occurrence.
    private let notice: String?
    /// True when `definition` is a new-task draft (see
    /// `TaskCardData.draftDefinition`): the screen is the
    /// add-task screen seeded from an existing card, so it
    /// shows no template list, no delete button and no
    /// 「タスクを作成」, copies the photo to a new file on
    /// save, and shows no previous actual time. Saving
    /// keeps the draft's fresh ID.
    private let isNewDraft: Bool
    /// True for 簡単タスクを追加: the same new-task
    /// editor and the same save, showing only the
    /// task name (focused at once), the start day,
    /// the start time and the estimate. Those three
    /// are optional and start blank; tapping an empty
    /// field fills it with today / the current time /
    /// the new-task estimate to choose from there.
    /// Everything not shown keeps the new-task
    /// defaults, the default tags included.
    private let isSimpleAdd: Bool

    /// Every editable screen value, for comparing the
    /// screen as opened with the screen now. Times keep
    /// only hour and minute, the parts saving reads.
    private struct DefinitionEditSnapshot: Equatable {
        var text: String
        var memo: String
        var shortcutName: String
        var selectedTags: Set<String>
        var newTag: String
        var hour: Int
        var minute: Int
        var repeatKind: TaskRepeatKind
        var weekdays: Set<Int>
        var monthDay: Int
        var intervalValue: Int
        var yearMonth: Int
        var normalDayShift: TaskNormalDayShift
        var repeatStyleID: String?
        var hasScheduledDate: Bool
        var startDay: Date
        var hasEndDay: Bool
        var endDay: Date
        var isEnabled: Bool
        var skipNextIfPendingExists: Bool
        var hasEstimate: Bool
        var estimateMinutes: Int
        var hasStartTime: Bool
        var deadlineKind: TaskDeadlineKind
        var deadlineHour: Int
        var deadlineMinute: Int
        var autoExpire: Bool
        var photoData: Data?
    }

    @State private var text: String
    @State private var memo: String
    @State private var shortcutName: String
    @State private var selectedTags: Set<String>
    @State private var newTag: String
    @State private var time: Date
    @State private var repeatKind: TaskRepeatKind
    @State private var weekdays: Set<Int>
    @State private var monthDay: Int
    @State private var intervalValue: Int
    @State private var yearMonth: Int
    @State private var normalDayShift: TaskNormalDayShift
    @State private var repeatStyleID: String?
    @State private var hasScheduledDate: Bool
    @State private var startDay: Date
    @State private var hasEndDay: Bool
    @State private var endDay: Date
    @State private var isEnabled: Bool
    @State private var skipNextIfPendingExists: Bool
    @State private var hasEstimate: Bool
    @State private var estimateMinutes: Int
    @State private var hasStartTime: Bool
    @State private var deadlineKind: TaskDeadlineKind
    @State private var deadlineTime: Date
    @State private var autoExpire: Bool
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
    /// Template list fold and search. State only: neither
    /// is saved, so every opening starts folded to one
    /// line with no query, and reset / backup are unchanged.
    @State private var showsTemplates = false
    @State private var templateQuery = ""
    @State private var shareLinkText: String?
    @State private var showingSendUnavailable = false
    /// The screen values as opened (or as last saved for
    /// sending), for the unsaved-changes judgement
    /// 「繰り返しタスクを送る」 makes before saving.
    @State private var initialSnapshot: DefinitionEditSnapshot
    /// The definition as last saved from this screen, so
    /// sending with no unsaved changes carries the saved
    /// values even after an earlier send saved edits.
    @State private var lastSavedDefinition: TaskDefinition?
    /// Set only for 簡単タスクを追加, so the task name
    /// can be typed as soon as the screen opens. The
    /// ordinary editor never takes the focus itself.
    @FocusState private var nameFieldFocused: Bool

    init(definition: TaskDefinition?,
         taskTags: [String],
         templates: [TaskTemplate] = [],
         editingTemplate: TaskTemplate? = nil,
         onUpsertTemplate: ((TaskTemplate) -> Void)? = nil,
         onDeleteTemplate: ((UUID) -> Void)? = nil,
         onSave: @escaping (TaskDefinition) -> Void,
         notice: String? = nil,
         onDelete: (() -> Void)? = nil,
         isConfirmation: Bool = false,
         onCreateTask: ((TaskDefinition) -> Void)? = nil,
         isNewDraft: Bool = false,
         isSimpleAdd: Bool = false,
         onSaveForSend: ((TaskDefinition,
                           @escaping (TaskDefinition?) -> Void)
                          -> Void)? = nil) {
        self.isConfirmation = isConfirmation
        self.notice = notice
        self.isNewDraft = isNewDraft
        self.isSimpleAdd = isSimpleAdd
        self.editingTemplate = editingTemplate
        self.onUpsertTemplate = onUpsertTemplate
        self.onDeleteTemplate = onDeleteTemplate
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCreateTask = onCreateTask
        self.onSaveForSend = onSaveForSend
        // Editing a template reuses the task fields, seeded from a
        // throwaway definition built from the template.
        let definition = editingTemplate.map { template in
            TaskDefinition(
                tags: template.tags,
                text: template.text,
                memo: template.memo,
                hour: template.hour,
                minute: template.minute,
                repeatKind: template.repeatKind,
                weekdays: template.weekdays,
                monthDay: template.monthDay,
                intervalValue: template.intervalValue,
                yearMonth: template.yearMonth,
                normalDayShift: template.normalDayShift,
                repeatStyleID: template.repeatStyleID,
                startDay: DayBoundary.current.logicalDate(for: Date()),
                hasScheduledDate: template.hasScheduledDate,
                estimateMinutes: template.estimateMinutes,
                skipNextIfPendingExists: template.skipNextIfPendingExists,
                photoFileName: template.photoFileName,
                hasStartTime: template.hasStartTime,
                deadlineKind: template.deadlineKind,
                deadlineHour: template.deadlineHour,
                deadlineMinute: template.deadlineMinute,
                autoExpire: template.autoExpire,
                shortcutName: template.shortcutName
            )
        } ?? definition
        self.definition = definition

        var options: [String] = []
        for tag in taskTags
            + templates.flatMap(\.tags)
            + (definition?.tags ?? []) {
            let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !options.contains(name) { options.append(name) }
        }
        self.tagOptions = options

        let calendar = Calendar.current
        let now = Date()
        let logicalToday = DayBoundary.current.logicalDate(for: now)
        let start = definition?.startDay ?? logicalToday
        // A brand-new task (no definition) starts with the
        // shared new-task defaults; an existing task, a
        // confirmation draft and a template keep their
        // recorded values.
        let defaultStart = NewTaskDefaults.startHourMinute(now: now)
        let initialHour = definition?.hour ?? defaultStart.hour
        let initialMinute = definition?.minute ?? defaultStart.minute
        _text = State(initialValue: definition?.text ?? "")
        _memo = State(initialValue: definition?.memo ?? "")
        _shortcutName = State(initialValue: definition?.shortcutName ?? "")
        // A brand-new task starts with the task
        // default tags selected (追加時の既定タグ;
        // unset keeps the old no-tag start), whatever
        // tag the list is showing; an existing task, a
        // confirmation draft, a new-task draft and a
        // template start from the tags they carry, and
        // a tagless one stays tagless instead of
        // silently taking the first task tag.
        let initialTags = definition?.tags
            ?? DefaultTags.initialTags(
                .task, available: taskTags)
        _selectedTags = State(
            initialValue: Set(initialTags))
        _newTag = State(initialValue: "")
        _time = State(initialValue: calendar.date(bySettingHour: initialHour,
                                                  minute: initialMinute,
                                                  second: 0,
                                                  of: now) ?? now)
        _repeatKind = State(initialValue: definition?.repeatKind ?? .once)
        _weekdays = State(initialValue: Set(definition?.weekdays
            ?? [calendar.component(.weekday, from: logicalToday)]))
        _monthDay = State(initialValue: definition?.monthDay
            ?? calendar.component(.day, from: logicalToday))
        _intervalValue = State(initialValue: definition?.intervalValue ?? 1)
        _yearMonth = State(initialValue: definition?.yearMonthValue
            ?? calendar.component(.month, from: logicalToday))
        _normalDayShift = State(initialValue: definition?.normalDayShift ?? .none)
        _repeatStyleID = State(initialValue: definition?.repeatStyleID)
        // A new task starts with today's date; clearing the
        // field makes it blank. A simple task instead
        // starts blank: 任意 means no value until the
        // empty field is tapped, which fills in today
        // (the logical day already held in startDay).
        let initialHasScheduledDate =
            definition?.hasScheduledDateValue
            ?? !isSimpleAdd
        _hasScheduledDate = State(
            initialValue: initialHasScheduledDate)
        _startDay = State(initialValue: start)
        _hasEndDay = State(initialValue: definition?.endDay != nil)
        _endDay = State(initialValue: definition?.endDay ?? start)
        _isEnabled = State(initialValue: (definition?.repeatKind ?? .once) == .once
            ? false
            : (definition?.isEnabled ?? true))
        _skipNextIfPendingExists = State(
            initialValue: definition?.skipsNextIfPendingExists ?? true
        )
        // A simple task's estimate also starts blank;
        // tapping the empty field fills in the new-task
        // default held in estimateMinutes.
        let initialHasEstimate = definition == nil
            ? (isSimpleAdd ? false
               : NewTaskDefaults.hasEstimate)
            : definition?.estimateMinutes != nil
        _hasEstimate = State(initialValue: initialHasEstimate)
        _estimateMinutes = State(initialValue:
            definition?.estimateMinutes
                ?? NewTaskDefaults.estimateMinutes)
        // A brand-new task starts with a start time at the
        // current time; an existing task (including one saved
        // before start times became optional) keeps the time
        // it has. A simple task starts blank instead, and
        // tapping the empty field fills in the current
        // time already held in time.
        let initialHasStartTime =
            definition?.hasStartTimeValue
            ?? (isSimpleAdd ? false
                : NewTaskDefaults.hasStartTime)
        _hasStartTime = State(initialValue: initialHasStartTime)
        _deadlineKind = State(initialValue: definition?.deadlineKind ?? .none)
        _deadlineTime = State(initialValue: calendar.date(
            bySettingHour: definition?.deadlineHour ?? 23,
            minute: definition?.deadlineMinute ?? 59,
            second: 0,
            of: Date()) ?? Date())
        _autoExpire = State(initialValue: definition?.autoExpires ?? false)
        _scheduledDateTime = State(initialValue: DayBoundary.current.notificationStart(
            scheduledDay: start,
            hour: initialHour,
            minute: initialMinute
        ))
        _photoData = State(initialValue: TaskPhotoStore.loadData(
            fileName: definition?.photoFileName
        ))
        // A draft's photo is copied on save, so the new task
        // never shares the source card's photo file.
        _photoChanged = State(initialValue: isNewDraft)
        _templates = State(initialValue: templates)
        _templateName = State(initialValue: editingTemplate?.name ?? "")
        _lastSavedDefinition = State(initialValue: definition)
        _initialSnapshot = State(initialValue:
            DefinitionEditSnapshot(
                text: definition?.text ?? "",
                memo: definition?.memo ?? "",
                shortcutName: definition?.shortcutName ?? "",
                selectedTags: Set(initialTags),
                newTag: "",
                hour: initialHour,
                minute: initialMinute,
                repeatKind: definition?.repeatKind ?? .once,
                weekdays: Set(definition?.weekdays
                    ?? [calendar.component(
                        .weekday, from: logicalToday)]),
                monthDay: definition?.monthDay
                    ?? calendar.component(.day, from: logicalToday),
                intervalValue: definition?.intervalValue ?? 1,
                yearMonth: definition?.yearMonthValue
                    ?? calendar.component(
                        .month, from: logicalToday),
                normalDayShift: definition?.normalDayShift ?? .none,
                repeatStyleID: definition?.repeatStyleID,
                hasScheduledDate: initialHasScheduledDate,
                startDay: calendar.startOfDay(for: start),
                hasEndDay: definition?.endDay != nil,
                endDay: calendar.startOfDay(
                    for: definition?.endDay ?? start),
                isEnabled: (definition?.repeatKind ?? .once) == .once
                    ? false
                    : (definition?.isEnabled ?? true),
                skipNextIfPendingExists:
                    definition?.skipsNextIfPendingExists ?? true,
                hasEstimate: initialHasEstimate,
                estimateMinutes: definition?.estimateMinutes
                    ?? NewTaskDefaults.estimateMinutes,
                hasStartTime: initialHasStartTime,
                deadlineKind: definition?.deadlineKind ?? .none,
                deadlineHour: definition?.deadlineHour ?? 23,
                deadlineMinute: definition?.deadlineMinute ?? 59,
                autoExpire: definition?.autoExpires ?? false,
                photoData: TaskPhotoStore.loadData(
                    fileName: definition?.photoFileName)))
    }

    private var definitionEditorTitle: String {
        if isSimpleAdd { return "簡単タスクを追加" }
        if editingTemplate != nil { return "テンプレートを編集" }
        if isNewDraft { return taskReuseScreenTitle(repeatKind: .once) }
        if isConfirmation { return "タスクを追加" }
        guard definition != nil else { return "新しいタスク" }
        return repeatKind == .once
            ? "タスクを編集" : "繰り返し設定を編集"
    }

    /// Deleting from this editor removes only the stored
    /// definition (or the template): occurrences already
    /// made, including today's and past ones, stay. The
    /// label follows the stored definition, not the
    /// repeat kind currently chosen on screen, because
    /// unsaved edits are not what gets deleted.
    private var deleteButtonTitle: String {
        if editingTemplate != nil { return "このテンプレートを削除" }
        return definition?.repeatKind == .once
            ? "このタスクの設定を削除" : "繰り返し設定を削除"
    }

    private var deleteConfirmationTitle: String {
        if editingTemplate != nil {
            return "このテンプレートを削除しますか？"
        }
        return definition?.repeatKind == .once
            ? "このタスクの設定を削除しますか？"
            : "繰り返し設定を削除しますか？"
    }

    private var deleteConfirmationMessage: String {
        if editingTemplate != nil {
            return "登録済みのタスクは消えません。"
        }
        if definition?.repeatKind == .once {
            return "表示中のタスクは消えません。"
        }
        return "今回分と過去分は消えません。新しい回は作られなくなります。"
    }

    /// The combination as it will be saved: the
    /// selected chips plus a new name typed but not
    /// yet added, in tag-list order.
    private var tagNames: [String] {
        var names = selectedTags
        if let pending = TagChipSelectionView
            .pendingTagName(newTag) {
            names.insert(pending)
        }
        return TaskTags.ordered(
            Array(names), by: tagOptions)
    }

    /// The editor's repeat fields as the value shared with
    /// reminders, so both editors show the same rows.
    private var scheduleBinding: Binding<RepeatSchedule> {
        Binding(
            get: {
                RepeatSchedule(
                    kind: repeatKind, weekdays: Array(weekdays),
                    monthDay: monthDay, intervalValue: intervalValue,
                    yearMonth: yearMonth, styleID: repeatStyleID,
                    normalDayShift: normalDayShift,
                    startDay: startDay,
                    hasScheduledDate: hasScheduledDate,
                    endDay: hasEndDay ? endDay : nil)
            },
            set: { schedule in
                repeatKind = schedule.kind
                weekdays = Set(schedule.weekdays)
                monthDay = schedule.monthDay
                intervalValue = schedule.intervalValue
                yearMonth = schedule.yearMonthValue
                normalDayShift = schedule.normalDayShift
                repeatStyleID = schedule.styleID
                hasScheduledDate = schedule.hasScheduledDateValue
                startDay = schedule.startDay
                hasEndDay = schedule.endDay != nil
                if let scheduleEndDay = schedule.endDay {
                    endDay = scheduleEndDay
                }
            })
    }

    private var validationMessage: String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return isSimpleAdd
                ? "タスク名を入力してください。"
                : "文言を入力してください。"
        }
        if let scheduleMessage = scheduleBinding.wrappedValue.validationMessage {
            return scheduleMessage
        }
        // Simple add only: a start time with no start
        // day is an error, and neither value is cleared
        // for the user. The ordinary editor keeps a
        // dateless one-off's start time unused, and a
        // repeat uses it on each occurrence's day, so
        // this must not spread there.
        if isSimpleAdd, !hasScheduledDate, hasStartTime {
            return "開始時刻を入れたら、開始日も入力してください。"
        }
        if hasEstimate, !(0...1440).contains(estimateMinutes) {
            return "目安時間は0分から1440分で入力してください。"
        }
        return nil
    }

    /// The preset the current three fields match, if any.
    /// Automatic expiry only counts with a deadline, the
    /// same way saving treats it.
    private var currentPreset: TaskCombinationPreset? {
        let effectiveAutoExpire = deadlineKind == .none
            ? false : autoExpire
        return TaskCombinationPreset.allCases.first {
            $0.deadlineKind == deadlineKind
                && $0.autoExpire == effectiveAutoExpire
                && $0.skipNextIfPendingExists
                    == skipNextIfPendingExists
        }
    }

    private var presetBinding: Binding<TaskCombinationPreset?> {
        Binding(
            get: { currentPreset },
            set: { preset in
                guard let preset else { return }
                deadlineKind = preset.deadlineKind
                autoExpire = preset.autoExpire
                skipNextIfPendingExists =
                    preset.skipNextIfPendingExists
            })
    }

    /// Photo picker section, shared by every task editor
    /// that shows it (new task, repeat settings, template).
    private var photoSection: some View {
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
    }

    var body: some View {
        NavigationStack {
            Form {
                if let notice {
                    Section {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if editingTemplate != nil {
                    Section("テンプレート名") {
                        TextField("テンプレート名", text: $templateName)
                    }
                } else if definition == nil, !isNewDraft,
                          !isSimpleAdd {
                    templateSection
                }
                Section {
                    TextField(isSimpleAdd ? "タスク名" : "文言",
                              text: $text)
                        .focused($nameFieldFocused)
                    if !isSimpleAdd {
                    TextField("メモ（任意）", text: $memo, axis: .vertical)
                        .lineLimit(1...3)
                    HStack {
                        TextField("ショートカット名・URL（任意）",
                                  text: $shortcutName)
                        Button("実行") {
                            TaskShortcutLauncher.run(shortcutName)
                        }
                        .disabled(shortcutName
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                            .isEmpty)
                    }
                    }
                }
                if !isSimpleAdd {
                Section("タグ") {
                    TagChipSelectionView(
                        options: tagOptions,
                        selected: $selectedTags,
                        newTag: $newTag)
                }
                }
                if repeatKind != .once {
                    Section("よく使う組み合わせ") {
                        Picker("組み合わせ", selection: presetBinding) {
                            ForEach(TaskCombinationPreset.allCases) { preset in
                                Text(preset.label)
                                    .tag(TaskCombinationPreset?.some(preset))
                            }
                            Text("カスタム")
                                .tag(TaskCombinationPreset?.none)
                        }
                    }
                }
                Section {
                    if isSimpleAdd {
                        OptionalTaskDateRow(
                            label: "開始日",
                            hasDate: $hasScheduledDate,
                            day: $startDay)
                        OptionalTaskDateRow(
                            label: "開始時刻",
                            hasDate: $hasStartTime,
                            day: $time,
                            displayedComponents:
                                .hourAndMinute)
                        OptionalTaskEstimateRow(
                            hasEstimate: $hasEstimate,
                            estimateMinutes:
                                $estimateMinutes)
                    } else {
                    OptionalTaskDateRow(
                        label: repeatKind == .once ? "予定日" : "開始日",
                        hasDate: $hasScheduledDate,
                        day: $startDay)
                    // A dateless one-off keeps its stored start
                    // time / deadline but does not use them
                    // until a date is entered again. A repeat
                    // with a blank start date still uses them
                    // on each occurrence's day.
                    let datelessOneOff = repeatKind == .once
                        && !hasScheduledDate
                    Toggle("開始時刻を設定", isOn: $hasStartTime)
                        .disabled(datelessOneOff)
                    if hasStartTime {
                        DatePicker("開始時刻", selection: $time, displayedComponents: .hourAndMinute)
                            .disabled(datelessOneOff)
                    }
                    Picker("期限", selection: $deadlineKind) {
                        ForEach(TaskDeadlineKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .disabled(datelessOneOff)
                    if deadlineKind == .time {
                        DatePicker("期限の時刻", selection: $deadlineTime,
                                   displayedComponents: .hourAndMinute)
                            .disabled(datelessOneOff)
                    }
                    if deadlineKind != .none {
                        Toggle("期限を過ぎたら自動で終了", isOn: $autoExpire)
                            .disabled(datelessOneOff)
                        if autoExpire, !datelessOneOff {
                            Text("過ぎたら「期限切れ」で終わります。開始中でも終わります。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if datelessOneOff {
                        Text("日付がない間は、期限と開始時刻は使いません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("目安時間を設定", isOn: $hasEstimate)
                    if hasEstimate {
                        MinutesDurationField(
                            title: "目安時間",
                            minutes: $estimateMinutes,
                            range: 0...1440)
                    }
                    if !isNewDraft,
                       let lastActual = definition?.lastActualSeconds {
                        LabeledContent("前回の実際時間", value: actualDurationText(lastActual))
                    }
                    RepeatScheduleEditorView(
                        schedule: scheduleBinding,
                        showsStartDay: false,
                        showsEndDay: false,
                        onKindChange: { kind in
                            isEnabled = kind != .once
                        })
                    }
                }
                if !isSimpleAdd,
                   editingTemplate == nil || repeatKind != .once {
                    Section {
                        if editingTemplate == nil {
                            Toggle("終了日を指定", isOn: $hasEndDay)
                            if hasEndDay {
                                DatePicker("終了日", selection: $endDay, displayedComponents: .date)
                            }
                            Toggle("繰り返し有効", isOn: $isEnabled)
                                .disabled(repeatKind == .once)
                        }
                        if repeatKind != .once {
                            Toggle("未完了が残っていたら次回分を作らない",
                                   isOn: $skipNextIfPendingExists)
                        }
                    }
                }
                if !isSimpleAdd {
                    photoSection
                }
                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if editingTemplate == nil, definition != nil,
                   !isNewDraft, !isConfirmation,
                   repeatKind != .once {
                    Section {
                        if let onCreateTask {
                        Button {
                            guard let saved = makeSavedDefinition()
                            else { return }
                            // Save the repeat edits first, then
                            // open the creation screen with the
                            // saved content. Cancelling creation
                            // afterwards leaves the repeat edits
                            // saved, which is acceptable.
                            onSave(saved)
                            dismiss()
                            DispatchQueue.main.asyncAfter(
                                deadline: .now() + 0.35) {
                                onCreateTask(saved)
                            }
                        } label: {
                            Label("タスクを作成",
                                  systemImage: "calendar.badge.plus")
                                .lineLimit(1)
                        }
                        .disabled(validationMessage != nil)
                        }
                        Button {
                            sendRepeat()
                        } label: {
                            Label("繰り返しタスクを送る",
                                  systemImage: "paperplane")
                                .lineLimit(1)
                        }
                        .disabled(validationMessage != nil)
                    } footer: {
                        Text(onCreateTask == nil ? "繰り返しの定義をリンクで送ります。保存していない変更は先に保存します。" : "日付を選んで、この繰り返しのタスクを1回分作ります。繰り返しの定義はリンクで送れます。保存していない変更は先に保存します。")
                    }
                }
                if definition != nil, onDelete != nil, !isNewDraft {
                    Section {
                        Button(deleteButtonTitle,
                               role: .destructive) {
                            showsDeleteConfirmation = true
                        }
                    }
                }
            }
            .navigationTitle(definitionEditorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard isSimpleAdd else { return }
                DispatchQueue.main.async {
                    nameFieldFocused = true
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(validationMessage != nil)
                }
            }
            .confirmationDialog(deleteConfirmationTitle,
                                isPresented: $showsDeleteConfirmation,
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(deleteConfirmationMessage)
            }
            .sheet(item: $editingTemplateItem) { template in
                TaskDefinitionEditView(
                    definition: nil,
                    taskTags: tagOptions,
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
            .taskSendLinkPresentation(
                title: "繰り返しタスクを送れません",
                shareLinkText: $shareLinkText,
                showingUnavailable: $showingSendUnavailable)
        }
    }

    // MARK: Templates in the add-task screen

    /// Templates matching the search query by name, tag,
    /// or the summary description shown under the name.
    /// An empty query shows every template, in the same
    /// order as before.
    private var filteredTemplates: [TaskTemplate] {
        let query = templateQuery.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return templates }
        return templates.filter { template in
            template.name.localizedCaseInsensitiveContains(query)
                || template.tags.contains {
                    $0.localizedCaseInsensitiveContains(query)
                }
                || template.summaryText
                    .localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder
    private var templateSection: some View {
        Section {
            if templates.isEmpty {
                Text("タスクを長押しして「テンプレートに保存」すると、ここから選んでタスク名だけ変えて登録できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    withAnimation {
                        showsTemplates.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("テンプレート \(templates.count)件")
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: showsTemplates
                              ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "テンプレート \(templates.count)件")
                .accessibilityHint(showsTemplates
                    ? "タップでテンプレートを閉じる"
                    : "タップでテンプレートを開く")
                if showsTemplates {
                    ListSearchFieldRow(
                        placeholder: "名前・タグ・説明で検索",
                        query: $templateQuery)
                    if filteredTemplates.isEmpty {
                        Text("条件に合うテンプレートはありません")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filteredTemplates) { template in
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
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteTemplate(template)
                            } label: {
                                Label("テンプレートを削除", systemImage: "trash")
                            }
                        }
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
            }
        } header: {
            if templates.isEmpty {
                Text("テンプレート")
            }
        } footer: {
            if !templates.isEmpty, showsTemplates {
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
        shortcutName = template.shortcutName ?? ""

        selectedTags = Set(template.tags)
        newTag = ""
        time = calendar.date(bySettingHour: template.hour,
                             minute: template.minute,
                             second: 0,
                             of: Date()) ?? Date()
        repeatKind = template.repeatKind
        weekdays = Set(template.weekdays)
        monthDay = template.monthDay
        intervalValue = template.intervalValue
        yearMonth = template.yearMonth
            ?? calendar.component(.month, from: logicalToday)
        normalDayShift = template.normalDayShift
        repeatStyleID = template.repeatStyleID
        hasScheduledDate = template.hasScheduledDateValue
        startDay = logicalToday
        hasEndDay = false
        endDay = logicalToday
        isEnabled = template.repeatKind != .once
        skipNextIfPendingExists = template.skipsNextIfPendingExists
        hasEstimate = template.estimateMinutes != nil
        estimateMinutes = template.estimateMinutes ?? 10
        scheduledDateTime = DayBoundary.current.notificationStart(
            scheduledDay: logicalToday,
            hour: template.hour,
            minute: template.minute
        )
        hasStartTime = template.hasStartTimeValue
        deadlineKind = template.deadlineKind
        deadlineTime = calendar.date(bySettingHour: template.deadlineHour ?? 23,
                                     minute: template.deadlineMinute ?? 59,
                                     second: 0,
                                     of: Date()) ?? Date()
        autoExpire = template.autoExpire ?? false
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

    private var currentSnapshot: DefinitionEditSnapshot {
        let calendar = Calendar.current
        return DefinitionEditSnapshot(
            text: text,
            memo: memo,
            shortcutName: shortcutName,
            selectedTags: selectedTags,
            newTag: newTag,
            hour: calendar.component(.hour, from: time),
            minute: calendar.component(.minute, from: time),
            repeatKind: repeatKind,
            weekdays: weekdays,
            monthDay: monthDay,
            intervalValue: intervalValue,
            yearMonth: yearMonth,
            normalDayShift: normalDayShift,
            repeatStyleID: repeatStyleID,
            hasScheduledDate: hasScheduledDate,
            startDay: calendar.startOfDay(for: startDay),
            hasEndDay: hasEndDay,
            endDay: calendar.startOfDay(for: endDay),
            isEnabled: isEnabled,
            skipNextIfPendingExists: skipNextIfPendingExists,
            hasEstimate: hasEstimate,
            estimateMinutes: estimateMinutes,
            hasStartTime: hasStartTime,
            deadlineKind: deadlineKind,
            deadlineHour: calendar.component(
                .hour, from: deadlineTime),
            deadlineMinute: calendar.component(
                .minute, from: deadlineTime),
            autoExpire: autoExpire,
            photoData: photoData)
    }

    private var hasUnsavedChanges: Bool {
        currentSnapshot != initialSnapshot
    }

    /// 「繰り返しタスクを送る」: shares the add-task
    /// link for this repeat definition itself, link only.
    /// Unsaved changes are saved first and the share
    /// sheet opens only after that save (including any
    /// tag confirmation it asks); with no unsaved changes
    /// nothing is saved, so saving's side effects never
    /// run for a send alone. A day-style repeat shows
    /// the reason instead, before anything is saved.
    /// The editor stays open under the share sheet.
    private func sendRepeat() {
        guard !repeatKind.namesDeviceLocalDayStyle(
            styleID: repeatStyleID) else {
            showingSendUnavailable = true
            return
        }
        guard validationMessage == nil else { return }
        guard hasUnsavedChanges else {
            if let definition = lastSavedDefinition ?? definition {
                shareLinkText = TaskSendLink.linkText(
                    for: definition, tagOrder: tagOptions)
                if shareLinkText == nil {
                    showingSendUnavailable = true
                }
            }
            return
        }
        guard let saved = makeSavedDefinition() else { return }
        let complete: (TaskDefinition?) -> Void = { result in
            guard let result else { return }
            lastSavedDefinition = result
            initialSnapshot = currentSnapshot
            photoChanged = false
            shareLinkText = TaskSendLink.linkText(
                for: result, tagOrder: tagOptions)
            if shareLinkText == nil {
                showingSendUnavailable = true
            }
        }
        if let onSaveForSend {
            onSaveForSend(saved, complete)
        } else {
            onSave(saved)
            complete(saved)
        }
    }

    private func save() {
        guard validationMessage == nil else { return }
        if let editingTemplate {
            saveTemplate(editingTemplate)
            return
        }
        guard let saved = makeSavedDefinition() else { return }
        onSave(saved)
        dismiss()
    }

    /// The definition as currently edited, writing a changed
    /// photo first. Shared by 保存 and 「タスクを作成」, so
    /// both save exactly the same repeat content.
    private func makeSavedDefinition() -> TaskDefinition? {
        guard validationMessage == nil else { return nil }
        var photoFileName = definition?.photoFileName
        if photoChanged {
            if let photoData {
                guard let savedName = TaskPhotoStore.save(data: photoData) else {
                    photoMessage = "写真を保存できませんでした。"
                    return nil
                }
                photoFileName = savedName
            } else {
                photoFileName = nil
            }
        }
        let calendar = Calendar.current
        let savedStartDay = startDay
        let savedTime = time
        let saved = TaskDefinition(
            id: definition?.id ?? UUID(),
            tags: tagNames,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
            hour: calendar.component(.hour, from: savedTime),
            minute: calendar.component(.minute, from: savedTime),
            repeatKind: repeatKind,
            weekdays: repeatKind == .monthlyWeekday
                ? [weekdays.sorted().first ?? 2] : Array(weekdays),
            monthDay: repeatKind == .monthlyWeekday
                ? min(max(monthDay, 1), 5) : monthDay,
            intervalValue: intervalValue,
            yearMonth: yearMonth,
            normalDayShift: normalDayShift,
            repeatStyleID: repeatStyleID,
            startDay: savedStartDay,
            hasScheduledDate: hasScheduledDate,
            endDay: hasEndDay ? endDay : nil,
            isEnabled: repeatKind == .once ? false : isEnabled,
            createdAt: definition?.createdAt ?? Date(),
            estimateMinutes: hasEstimate ? estimateMinutes : nil,
            // A draft keeps its fresh ID (above) and none of
            // the source task's history.
            lastActualSeconds: isNewDraft
                ? nil : definition?.lastActualSeconds,
            skipNextIfPendingExists: skipNextIfPendingExists,
            originDefinitionID: isNewDraft
                ? nil : definition?.originDefinitionID,
            skippedScheduledDays: isNewDraft
                ? nil : definition?.skippedScheduledDays,
            photoFileName: photoFileName,
            hasStartTime: hasStartTime,
            deadlineKind: deadlineKind,
            deadlineHour: calendar.component(.hour, from: deadlineTime),
            deadlineMinute: calendar.component(.minute, from: deadlineTime),
            autoExpire: deadlineKind == .none ? false : autoExpire,
            shortcutName: shortcutName
        )
        return saved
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
            tags: tagNames,
            text: trimmedText,
            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
            hour: calendar.component(.hour, from: time),
            minute: calendar.component(.minute, from: time),
            repeatKind: repeatKind,
            weekdays: repeatKind == .monthlyWeekday
                ? [weekdays.sorted().first ?? 2] : Array(weekdays),
            monthDay: repeatKind == .monthlyWeekday
                ? min(max(monthDay, 1), 5) : monthDay,
            intervalValue: intervalValue,
            yearMonth: yearMonth,
            normalDayShift: normalDayShift,
            repeatStyleID: repeatStyleID,
            estimateMinutes: hasEstimate ? estimateMinutes : nil,
            skipNextIfPendingExists: skipNextIfPendingExists,
            photoFileName: photoFileName,
            createdAt: editingTemplate.createdAt,
            hasStartTime: hasStartTime,
            deadlineKind: deadlineKind,
            deadlineHour: calendar.component(.hour, from: deadlineTime),
            deadlineMinute: calendar.component(.minute, from: deadlineTime),
            autoExpire: deadlineKind == .none ? false : autoExpire,
            shortcutName: shortcutName,
            hasScheduledDate: hasScheduledDate
        )
        onUpsertTemplate?(saved)
        dismiss()
    }
}

// MARK: - Occurrence edit view

/// One stop in the task editor's previous/next sequence. A
/// preview is only a scheduled repeat occurrence: showing it
/// never creates a real task.
enum TaskEditNavigationItem: Identifiable {
    case card(TaskCardData)
    case preview(TaskRepeatPreviewEntry)

    var id: String {
        switch self {
        case .card(let card): return "card-\(card.id.uuidString)"
        case .preview(let entry): return "preview-\(entry.id)"
        }
    }
}

/// Position and movement for the thin previous/next strip
/// under the editor title.
struct TaskEditNavigationContext {
    let index: Int
    let count: Int
    let onMove: (Int) -> Void
}

/// 「今回分を編集」: edits only this occurrence. Saving stores the
/// items that differ from the definition as overrides on the
/// occurrence; the repeat settings themselves are edited from
/// 「繰り返し設定を編集」. One-off tasks use the same screen as
/// an independent task (no repeat or end date shown). The same
/// screen is also the 「タスクを作成」 creation screen for a
/// repeat: it starts from the repeat's values with today's
/// date, shows no repeat or end date, and hands the entered
/// values back instead of saving an existing occurrence.
struct TaskOccurrenceEditView: View {
    enum Mode {
        case editOccurrence
        case createFromRepeat
        case preview
    }

    var mode: Mode = .editOccurrence
    /// Title for the create-from-repeat screen when it was
    /// opened by reusing an existing occurrence; nil keeps
    /// 「タスクを作成」 for the repeat editor's own route.
    var creationTitle: String? = nil
    @Environment(\.dismiss) private var dismiss

    let card: TaskCardData
    /// Kept for call-site compatibility; saving goes through
    /// `onSaveEdit` now.
    let onSaveMemo: (String) -> Void
    /// Kept for call-site compatibility; no longer used here.
    var onSaveDefinition: ((TaskDefinition) -> Void)? = nil
    var onPause: (() -> Void)? = nil
    var onPostpone: (() -> Void)? = nil
    let onEditDefinition: () -> Void
    /// Whether 「繰り返し設定を編集」 is offered. Decided by
    /// the caller from the latest definition, so a completed
    /// occurrence can open it while a deleted definition or
    /// a one-off task cannot.
    var canEditDefinition: Bool = false
    /// Existing task tags offered in the tag picker.
    var taskTags: [String] = []
    /// (text, tags, hasStartTime, hour, minute, estimateMinutes,
    /// deadlineKind, deadlineHour, deadlineMinute, autoExpire,
    /// memo, shortcutName, effectiveDay)
    var onSaveEdit: ((String, [String], Bool, Int, Int, Int?,
                      TaskDeadlineKind, Int?, Int?, Bool, String,
                      String, Date?) -> Void)? = nil
    /// 「繰り返し設定に戻す」: clears this occurrence's overrides.
    var onResetOverrides: (() -> Void)? = nil
    /// Edited actual start/end from the 実績 section:
    /// called on save when they changed, and at once
    /// for the start icon, which saves only the
    /// actual start and keeps this screen open.
    var onSaveActualTiming: ((Date?, Date?) -> Void)? = nil
    /// Past list only: reopen / delete this finished
    /// occurrence, from this screen only (no swipe or
    /// long-press route), each behind its confirmation.
    var onReopen: (() -> Void)? = nil
    var onDeleteOccurrence: (() -> Void)? = nil
    /// Previous/next sequence from the normal or future list.
    /// Nil for creation and other entrances.
    var navigationContext: TaskEditNavigationContext? = nil
    /// 流用 from this occurrence. Shown only
    /// in edit mode when set; unsaved changes are saved
    /// first, and the caller opens the creation screen over
    /// this detail instead of replacing it.
    var onCreateNewTask: (() -> Void)? = nil
    /// 「テンプレートに保存」 from this occurrence, with the
    /// same save-first rule. The caller presents the shared
    /// template alert over this detail.
    var onSaveTemplate: (() -> Void)? = nil
    /// True when the caller presents the repeat editor as a
    /// sheet over this detail: 「繰り返し設定を編集」 then
    /// keeps this detail open instead of dismissing it and
    /// handing over to the caller.
    var opensDefinitionEditorInPlace: Bool = false

    @State private var text: String
    @State private var selectedTags: Set<String>
    @State private var newTag = ""
    @State private var hasStartTime: Bool
    @State private var startTime: Date
    @State private var hasEstimate: Bool
    @State private var estimateMinutes: Int
    @State private var deadlineKind: TaskDeadlineKind
    @State private var deadlineTime: Date
    @State private var autoExpire: Bool
    @State private var memo: String
    @State private var shortcutName: String
    /// Actual start/end as the 実績 section shows
    /// them: a completed occurrence shows its
    /// recorded start and end; a pending one shows
    /// its running start (or blank) and no end;
    /// skipped/expired show both blank.
    @State private var actualStartedAt: Date?
    @State private var actualCompletedAt: Date?
    /// The day this occurrence belongs to (its effective
    /// day), or nil when its date field is blank.
    @State private var occurrenceDay: Date?
    /// Picker value kept while the date is blank, so tapping
    /// the empty field offers a sensible day to choose.
    @State private var occurrenceDayAnchor: Date
    @State private var initialSnapshot: EditSnapshot
    @State private var pendingMoveDirection: Int?
    @State private var showingReopenConfirm = false
    @State private var showingDeleteConfirm = false
    /// The add-task link being shared by 「タスクを送る」,
    /// built after any unsaved changes are saved. Nil
    /// while no share sheet is up.
    @State private var shareLinkText: String?
    @State private var showingSendUnavailable = false

    /// Every editable value as last saved, used only to
    /// decide whether moving to the previous/next task
    /// needs confirmation. The actual times move to
    /// the saved start when the start icon saves it
    /// alone, so that start is not later read as an
    /// unsaved change; every other field keeps its
    /// opening value until the whole screen saves.
    private struct EditSnapshot: Equatable {
        var text: String
        var selectedTags: Set<String>
        var newTag: String
        var hasStartTime: Bool
        var startHour: Int
        var startMinute: Int
        var hasEstimate: Bool
        var estimateMinutes: Int
        var deadlineKind: TaskDeadlineKind
        var deadlineHour: Int
        var deadlineMinute: Int
        var autoExpire: Bool
        var memo: String
        var shortcutName: String
        var occurrenceDay: Date?
        var actualStartedAt: Date?
        var actualCompletedAt: Date?
    }

    init(card: TaskCardData,
         onSaveMemo: @escaping (String) -> Void,
         onSaveDefinition: ((TaskDefinition) -> Void)? = nil,
         onPause: (() -> Void)? = nil,
         onPostpone: (() -> Void)? = nil,
         onEditDefinition: @escaping () -> Void,
         canEditDefinition: Bool = false,
         taskTags: [String] = [],
         onSaveEdit: ((String, [String], Bool, Int, Int, Int?,
                       TaskDeadlineKind, Int?, Int?, Bool, String,
                       String, Date?) -> Void)? = nil,
         onResetOverrides: (() -> Void)? = nil,
         onSaveActualTiming: ((Date?, Date?) -> Void)? = nil,
         onReopen: (() -> Void)? = nil,
         onDeleteOccurrence: (() -> Void)? = nil,
         mode: Mode = .editOccurrence,
         creationTitle: String? = nil,
         initialDay: Date? = nil,
         navigationContext: TaskEditNavigationContext? = nil,
         onCreateNewTask: (() -> Void)? = nil,
         onSaveTemplate: (() -> Void)? = nil,
         opensDefinitionEditorInPlace: Bool = false) {
        self.mode = mode
        self.creationTitle = creationTitle
        self.card = card
        self.onSaveMemo = onSaveMemo
        self.onSaveDefinition = onSaveDefinition
        self.onPause = onPause
        self.onPostpone = onPostpone
        self.onEditDefinition = onEditDefinition
        self.canEditDefinition = canEditDefinition
        self.taskTags = taskTags
        self.onSaveEdit = onSaveEdit
        self.onResetOverrides = onResetOverrides
        self.onSaveActualTiming = onSaveActualTiming
        self.onReopen = onReopen
        self.onDeleteOccurrence = onDeleteOccurrence
        self.navigationContext = navigationContext
        self.onCreateNewTask = onCreateNewTask
        self.onSaveTemplate = onSaveTemplate
        self.opensDefinitionEditorInPlace =
            opensDefinitionEditorInPlace
        // Every field starts from this occurrence's effective
        // values, so an already-overridden occurrence reopens
        // showing its own values.
        let effective = card.effective
        let calendar = Calendar.current
        _text = State(initialValue: effective.text)
        _selectedTags = State(initialValue: Set(effective.tags))
        _hasStartTime = State(initialValue: effective.storedHasStartTime)
        _startTime = State(initialValue: calendar.date(
            bySettingHour: effective.hour,
            minute: effective.minute,
            second: 0,
            of: Date()) ?? Date())
        _hasEstimate = State(initialValue: effective.estimateMinutes != nil)
        _estimateMinutes = State(initialValue: effective.estimateMinutes ?? 10)
        _deadlineKind = State(initialValue: effective.storedDeadlineKind)
        _deadlineTime = State(initialValue: calendar.date(
            bySettingHour: effective.storedDeadlineHour ?? 23,
            minute: effective.storedDeadlineMinute ?? 59,
            second: 0,
            of: Date()) ?? Date())
        _autoExpire = State(initialValue: effective.storedAutoExpires)
        _memo = State(initialValue: effective.memo)
        _shortcutName = State(initialValue: effective.shortcutName ?? "")
        let initialActualStartedAt: Date? =
            card.isCompleted
            ? card.occurrence.actualStartedAt
            : (card.isPending
                ? card.occurrence.startedAt : nil)
        let initialActualCompletedAt: Date? =
            card.isCompleted
            ? card.occurrence.completedAt : nil
        _actualStartedAt = State(
            initialValue: initialActualStartedAt)
        _actualCompletedAt = State(
            initialValue: initialActualCompletedAt)
        // The date field shows the actual calendar date of
        // the logical day plus start time, so a task for the
        // 12/26 logical day starting 12/27 3:00 (4:00
        // boundary) reopens as 12/27 3:00 and saving it again
        // does not shift the day.
        let anchorOccurrenceDay = initialDay
            ?? card.occurrence.actualCalendarDay
            ?? DayBoundary.current.calendarDay(
                logicalDay: card.occurrence.effectiveDay,
                hasStartTime: effective.storedHasStartTime,
                hour: effective.hour, minute: effective.minute)
        let initialOccurrenceDay: Date? =
            (initialDay != nil || effective.hasScheduledDate)
            ? anchorOccurrenceDay : nil
        _occurrenceDay = State(initialValue: initialOccurrenceDay)
        _occurrenceDayAnchor = State(
            initialValue: anchorOccurrenceDay)
        _initialSnapshot = State(initialValue: EditSnapshot(
            text: effective.text,
            selectedTags: Set(effective.tags),
            newTag: "",
            hasStartTime: effective.storedHasStartTime,
            startHour: effective.hour,
            startMinute: effective.minute,
            hasEstimate: effective.estimateMinutes != nil,
            estimateMinutes: effective.estimateMinutes ?? 10,
            deadlineKind: effective.storedDeadlineKind,
            deadlineHour: effective.storedDeadlineHour ?? 23,
            deadlineMinute: effective.storedDeadlineMinute ?? 59,
            autoExpire: effective.storedAutoExpires,
            memo: effective.memo,
            shortcutName: effective.shortcutName ?? "",
            occurrenceDay: initialOccurrenceDay.map {
                calendar.startOfDay(for: $0)
            },
            actualStartedAt: initialActualStartedAt,
            actualCompletedAt: initialActualCompletedAt))
        _pendingMoveDirection = State(initialValue: nil)
    }

    /// Task tags for the chips, keeping the current
    /// tags selectable even when the caller did not
    /// pass them.
    private var tagOptions: [String] {
        var options: [String] = []
        for tag in taskTags + card.effective.tags {
            let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !options.contains(name) { options.append(name) }
        }
        return options
    }

    /// The combination as it will be saved, in
    /// tag-list order, a typed-but-not-added new name
    /// included.
    private var tagNames: [String] {
        var names = selectedTags
        if let pending = TagChipSelectionView
            .pendingTagName(newTag) {
            names.insert(pending)
        }
        return TaskTags.ordered(
            Array(names), by: tagOptions)
    }

    private var deleteConfirmTitle: String {
        switch card.occurrence.status {
        case .completed:
            return "完了しているタスクです。削除してよいですか？"
        case .skipped:
            return "\(SkipActionWording.title)にしたタスクです。削除してよいですか？"
        case .expired:
            return "期限切れのタスクです。削除してよいですか？"
        default:
            return "削除してよいですか？"
        }
    }

    /// The validation reasons outside the actual
    /// times, kept apart so the actual-time rows can
    /// freeze while one of these stands yet stay
    /// editable to correct the actual times
    /// themselves. The combined message keeps the
    /// order it always had: name, actual, estimate.
    private var nameValidationMessage: String? {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? "名前を入力してください。" : nil
    }

    private var estimateValidationMessage: String? {
        hasEstimate && !(0...1440).contains(estimateMinutes)
            ? "目安時間は0分から1440分で入力してください。"
            : nil
    }

    private var validationMessage: String? {
        if let nameValidationMessage {
            return nameValidationMessage
        }
        if mode == .editOccurrence,
           let message = actualTimingValidationMessage(
               startedAt: actualStartedAt,
               completedAt: actualCompletedAt) {
            return message
        }
        return estimateValidationMessage
    }

    /// The start / complete action the icon at the
    /// right end of the 実績 header offers, judged
    /// from the actual values on screen: no start
    /// yet offers start, a start with no end offers
    /// complete, and an end standing offers neither.
    /// A completed occurrence whose end was cleared
    /// on screen follows the screen values again;
    /// skipped and expired occurrences never offer it.
    private enum ActualTimingAction {
        case start
        case complete
    }

    private var actualTimingAction: ActualTimingAction? {
        guard mode == .editOccurrence,
              card.isPending || card.isCompleted,
              actualCompletedAt == nil else { return nil }
        return actualStartedAt == nil ? .start : .complete
    }

    /// The header icon for the shared 実績 section,
    /// in the same form as the list icons. It stops
    /// with the save button while anything on screen
    /// cannot be saved; the section also freezes it
    /// with the actual rows while the name or the
    /// estimate cannot be saved.
    private var actualTimingHeaderAction:
        ActualTimingHeaderAction? {
        guard let action = actualTimingAction else {
            return nil
        }
        return ActualTimingHeaderAction(
            systemName: action == .start
                ? "play.circle.fill"
                : "checkmark.circle.fill",
            color: action == .start ? .teal : .green,
            accessibilityLabel:
                action == .start ? "開始" : "完了",
            isEnabled: validationMessage == nil,
            perform: { performActualTimingAction() })
    }

    /// The header icon, for starting and then
    /// completing at once without leaving this
    /// screen in between. Start stamps the actual
    /// start with this moment (seconds zeroed, the
    /// same form as every actual time), saves only
    /// that through the same actual-timing path as
    /// a save, and stays open showing the complete
    /// icon; other unsaved changes stay unsaved, so
    /// cancelling after a start keeps the start and
    /// drops them. Complete stamps the actual end
    /// (never before a start corrected into the
    /// future, and keeping a start corrected by
    /// hand), then saves the whole screen through
    /// the same `saveAll()` as the save button and
    /// closes, so no unsaved change is dropped.
    private func performActualTimingAction() {
        guard validationMessage == nil,
              let action = actualTimingAction else { return }
        let now = dateWithSecondsZeroed(Date())
        switch action {
        case .start:
            actualStartedAt = now
            actualCompletedAt = nil
            onSaveActualTiming?(now, nil)
            initialSnapshot.actualStartedAt = now
            initialSnapshot.actualCompletedAt = nil
        case .complete:
            actualCompletedAt = max(
                now,
                optionalDateWithSecondsZeroed(actualStartedAt)
                    ?? now)
            saveAll()
            dismiss()
        }
    }

    private func saveAll() {
        guard validationMessage == nil else { return }
        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: startTime)
        let deadlineParts = calendar.dateComponents(
            [.hour, .minute], from: deadlineTime)
        onSaveEdit?(
            text.trimmingCharacters(in: .whitespacesAndNewlines),
            tagNames,
            hasStartTime,
            startParts.hour ?? card.effective.hour,
            startParts.minute ?? card.effective.minute,
            hasEstimate ? estimateMinutes : nil,
            deadlineKind,
            deadlineKind == .time ? deadlineParts.hour : nil,
            deadlineKind == .time ? deadlineParts.minute : nil,
            deadlineKind == .none ? false : autoExpire,
            memo,
            shortcutName,
            occurrenceDay
        )
        if mode == .editOccurrence,
           (actualStartedAt != initialSnapshot.actualStartedAt
            || actualCompletedAt
                != initialSnapshot.actualCompletedAt) {
            onSaveActualTiming?(
                optionalDateWithSecondsZeroed(actualStartedAt),
                optionalDateWithSecondsZeroed(actualCompletedAt))
        }
    }

    private var currentSnapshot: EditSnapshot {
        let calendar = Calendar.current
        let startParts = calendar.dateComponents(
            [.hour, .minute], from: startTime)
        let deadlineParts = calendar.dateComponents(
            [.hour, .minute], from: deadlineTime)
        return EditSnapshot(
            text: text,
            selectedTags: selectedTags,
            newTag: newTag,
            hasStartTime: hasStartTime,
            startHour: startParts.hour ?? card.effective.hour,
            startMinute: startParts.minute ?? card.effective.minute,
            hasEstimate: hasEstimate,
            estimateMinutes: estimateMinutes,
            deadlineKind: deadlineKind,
            deadlineHour: deadlineParts.hour ?? 23,
            deadlineMinute: deadlineParts.minute ?? 59,
            autoExpire: autoExpire,
            memo: memo,
            shortcutName: shortcutName,
            occurrenceDay: occurrenceDay.map {
                calendar.startOfDay(for: $0)
            },
            actualStartedAt: actualStartedAt,
            actualCompletedAt: actualCompletedAt)
    }

    private var hasUnsavedChanges: Bool {
        mode == .editOccurrence
            && currentSnapshot != initialSnapshot
    }

    /// 「タスクを送る」: shares the add-task link for this
    /// task, link only, through the share sheet. Unsaved
    /// changes are saved first, like 流用,
    /// and the link is built from the values on screen
    /// (this occurrence's effective values) plus the
    /// definition's repeat settings, so it carries what
    /// was just saved even though `card` is still the
    /// opening snapshot. A day-style repeat cannot be
    /// sent: its 過ごし方 id names a style on this device
    /// only, so the reason is shown instead, before
    /// anything is saved. The photo and the shortcut
    /// name never travel.
    private func sendTask() {
        let definition = card.definition
        guard !definition.repeatKind
            .namesDeviceLocalDayStyle(
                styleID: definition.repeatStyleID) else {
            showingSendUnavailable = true
            return
        }
        guard validationMessage == nil else { return }
        if hasUnsavedChanges { saveAll() }
        let calendar = Calendar.current
        let startParts = calendar.dateComponents(
            [.hour, .minute], from: startTime)
        let deadlineParts = calendar.dateComponents(
            [.hour, .minute], from: deadlineTime)
        // The definition's values through the shared
        // builder, overwritten with this occurrence's
        // effective values on screen.
        var parameters = TaskSendLink.parameters(
            for: definition, tagOrder: tagOptions)
        parameters.title = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        parameters.memo = memo
        parameters.estimateMinutes = hasEstimate
            ? estimateMinutes : nil
        // The date the link carries: a one-off task sends
        // its own day (the logical day its actual date and
        // start time fall in, as saving reads them; blank
        // stays blank), while a repeat keeps the
        // definition's start day from the shared builder,
        // the anchor its interval and month counting hang
        // from.
        if definition.repeatKind == .once {
            parameters.scheduledDay = occurrenceDay.map { day in
                DayBoundary.current.logicalDay(
                    calendarDay: day,
                    hasStartTime: hasStartTime,
                    hour: startParts.hour ?? definition.hour,
                    minute: startParts.minute ?? definition.minute)
            }
        }
        parameters.tags = tagNames
        parameters.tag = tagNames.first ?? ""
        parameters.deadlineKind = deadlineKind
        parameters.deadlineHour = deadlineKind == .time
            ? deadlineParts.hour : nil
        parameters.deadlineMinute = deadlineKind == .time
            ? deadlineParts.minute : nil
        parameters.autoExpire =
            deadlineKind != .none && autoExpire
        if hasStartTime {
            parameters.startHour =
                startParts.hour ?? definition.hour
            parameters.startMinute =
                startParts.minute ?? definition.minute
        } else {
            parameters.startHour = nil
            parameters.startMinute = nil
        }
        shareLinkText = parameters.linkURL()?.absoluteString
    }

    private func requestMove(_ direction: Int) {
        guard let navigationContext else { return }
        let destination = navigationContext.index + direction
        guard (0..<navigationContext.count).contains(destination)
        else { return }
        if hasUnsavedChanges {
            pendingMoveDirection = direction
        } else {
            navigationContext.onMove(direction)
        }
    }

    /// Thin strip under the title. It stays outside the form
    /// so a read-only preview can still move, and its labels
    /// shrink on one line instead of crowding the title bar.
    @ViewBuilder
    private var navigationStrip: some View {
        if let navigationContext {
            HStack(spacing: 8) {
                Button {
                    requestMove(-1)
                } label: {
                    Label("前のタスク", systemImage: "chevron.left")
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .disabled(navigationContext.index <= 0)
                .opacity(navigationContext.index <= 0 ? 0.35 : 1)

                Spacer(minLength: 4)

                Text("\(navigationContext.index + 1) / \(navigationContext.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)

                Spacer(minLength: 4)

                Button {
                    requestMove(1)
                } label: {
                    HStack(spacing: 4) {
                        Text("次のタスク")
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Image(systemName: "chevron.right")
                    }
                }
                .disabled(
                    navigationContext.index
                        >= navigationContext.count - 1)
                .opacity(
                    navigationContext.index
                        >= navigationContext.count - 1 ? 0.35 : 1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        guard abs(value.translation.width) >= 20,
                              abs(value.translation.width)
                                > abs(value.translation.height)
                        else { return }
                        requestMove(
                            value.translation.width < 0 ? 1 : -1)
                    })
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                navigationStrip
                Form {
                    editorFormSections
                }
                .disabled(mode == .preview)
            }
            .navigationTitle(mode == .createFromRepeat
                ? (creationTitle ?? "タスクを作成")
                : (mode == .preview
                    ? "作成予定"
                    : (card.definition.repeatKind == .once
                        ? "タスクを編集" : "今回分を編集")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(mode == .preview ? "閉じる" : "キャンセル") {
                        dismiss()
                    }
                }
                if mode != .preview {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(mode == .createFromRepeat ? "作成" : "保存") {
                            saveAll()
                            dismiss()
                        }
                        .disabled(validationMessage != nil)
                    }
                }
            }
            .confirmationDialog(
                "このタスクを未完了に戻しますか？",
                isPresented: $showingReopenConfirm,
                titleVisibility: .visible) {
                Button("戻す") {
                    onReopen?()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("この回だけ未完了に戻ります。消えたタグは復活せず、「すべて」の一覧で見えます。保存していない変更は保存されません。")
            }
            .confirmationDialog(
                deleteConfirmTitle,
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible) {
                Button("削除する", role: .destructive) {
                    onDeleteOccurrence?()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(card.definition.repeatKind == .once
                    ? "このタスクだけ削除します。保存していない変更は保存されません。"
                    : "この回だけ削除します。繰り返しや他の回は消えません。保存していない変更は保存されません。")
            }
            .confirmationDialog(
                "変更を保存しますか？",
                isPresented: Binding(
                    get: { pendingMoveDirection != nil },
                    set: { if !$0 { pendingMoveDirection = nil } }),
                titleVisibility: .visible) {
                Button("保存して移動") {
                    guard let direction = pendingMoveDirection
                    else { return }
                    pendingMoveDirection = nil
                    saveAll()
                    navigationContext?.onMove(direction)
                }
                .disabled(validationMessage != nil)
                Button("保存せず移動", role: .destructive) {
                    guard let direction = pendingMoveDirection
                    else { return }
                    pendingMoveDirection = nil
                    navigationContext?.onMove(direction)
                }
                Button("キャンセル", role: .cancel) {
                    pendingMoveDirection = nil
                }
            } message: {
                Text("保存していない変更があります。")
            }
            .taskSendLinkPresentation(
                title: "タスクを送れません",
                shareLinkText: $shareLinkText,
                showingUnavailable: $showingSendUnavailable)
        }
    }

    // Split out of `body` so the Form contents type-check
    // separately from the navigation and dialog modifiers.
    @ViewBuilder
    private var editorFormSections: some View {
                if card.effective.photoFileName != nil {
                    Section {
                        TaskPhotoView(fileName: card.effective.photoFileName,
                                      width: nil, height: 220, cornerRadius: 16)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    TextField("名前", text: $text)
                    TagChipSelectionView(
                        options: tagOptions,
                        selected: $selectedTags,
                        newTag: $newTag)
                    HStack {
                        TextField("ショートカット名・URL（任意）",
                                  text: $shortcutName)
                        Button("実行") {
                            TaskShortcutLauncher.run(shortcutName)
                        }
                        .disabled(shortcutName
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                            .isEmpty)
                    }
                    if mode == .editOccurrence,
                       let lastActual = card.definition.lastActualSeconds {
                        LabeledContent("前回の実際時間",
                                       value: actualDurationText(lastActual))
                    }
                }
                if mode == .editOccurrence {
                    ActualTimingEditSection(
                        startedAt: $actualStartedAt,
                        completedAt: $actualCompletedAt,
                        canAddStart:
                            initialSnapshot.actualStartedAt == nil
                            && (card.isPending
                                || card.isCompleted),
                        canEditEnd: card.isPending
                                || card.isCompleted,
                        // While the name or the estimate
                        // cannot be saved, the actual
                        // rows freeze too; an actual-time
                        // problem alone leaves them
                        // editable so it can be corrected.
                        isEnabled: nameValidationMessage == nil
                            && estimateValidationMessage == nil,
                        headerAction: actualTimingHeaderAction)
                }
                Section {
                    OptionalTaskDateRow(
                        label: "日付",
                        hasDate: Binding(
                            get: { occurrenceDay != nil },
                            set: {
                                occurrenceDay = $0
                                    ? occurrenceDayAnchor : nil
                            }),
                        day: Binding(
                            get: { occurrenceDay ?? occurrenceDayAnchor },
                            set: {
                                occurrenceDayAnchor = $0
                                occurrenceDay = $0
                            }))
                    Toggle("開始時刻を設定", isOn: $hasStartTime)
                        .disabled(occurrenceDay == nil)
                    if hasStartTime {
                        DatePicker("開始時刻", selection: $startTime,
                                   displayedComponents: .hourAndMinute)
                            .disabled(occurrenceDay == nil)
                    }
                    Picker("期限", selection: $deadlineKind) {
                        ForEach(TaskDeadlineKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .disabled(occurrenceDay == nil)
                    if deadlineKind == .time {
                        DatePicker("期限の時刻", selection: $deadlineTime,
                                   displayedComponents: .hourAndMinute)
                            .disabled(occurrenceDay == nil)
                    }
                    if deadlineKind != .none {
                        Toggle("期限を過ぎたら自動で終了", isOn: $autoExpire)
                            .disabled(occurrenceDay == nil)
                        if autoExpire, occurrenceDay != nil {
                            Text("過ぎたら「期限切れ」で終わります。開始中でも終わります。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if occurrenceDay == nil {
                        Text("日付がない間は、期限と開始時刻は使いません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("目安時間を設定", isOn: $hasEstimate)
                    if hasEstimate {
                        MinutesDurationField(
                            title: "目安時間",
                            minutes: $estimateMinutes,
                            range: 0...1440)
                    }
                }
                // Grouped so this Form stays within the
                // ViewBuilder child limit: the 実績 section
                // above took it one past the limit.
                Group {
                Section("メモ") {
                    TextEditor(text: $memo)
                        .frame(minHeight: 80)
                }
                if mode != .preview, let validationMessage {
                    Section {
                        Text(validationMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                }
                if mode == .editOccurrence, card.isPending,
                   card.occurrence.startedAt != nil, let onPause {
                    Section {
                        Button {
                            onPause()
                            dismiss()
                        } label: {
                            Label("一時停止", systemImage: "pause.circle.fill")
                        }
                    }
                }
                if mode == .editOccurrence, card.isPending,
                   occurrenceDay != nil, let onPostpone {
                    Section {
                        Button {
                            onPostpone()
                            dismiss()
                        } label: {
                            Label("明日にする", systemImage: "calendar.badge.plus")
                        }
                    }
                }
                if mode == .editOccurrence, !card.isPending,
                   onReopen != nil || onDeleteOccurrence != nil {
                    Section {
                        if onReopen != nil {
                            Button {
                                showingReopenConfirm = true
                            } label: {
                                Label("未完了に戻す",
                                      systemImage: "arrow.uturn.backward.circle")
                            }
                        }
                        if onDeleteOccurrence != nil {
                            Button(role: .destructive) {
                                showingDeleteConfirm = true
                            } label: {
                                Label(card.definition.repeatKind == .once
                                          ? "このタスクを削除"
                                          : "この回を削除",
                                      systemImage: "trash")
                            }
                        }
                    }
                }
                // Repeat settings are edited through the
                // latest definition when the caller offers it
                // (pending or completed occurrence, definition
                // still present and repeating). Resetting this
                // occurrence's overrides is offered separately.
                if mode == .editOccurrence,
                   canEditDefinition
                       || card.occurrence.hasOverrides {
                    Section {
                    if canEditDefinition {
                    Button {
                        saveAll()
                        if opensDefinitionEditorInPlace {
                            // The caller sheets the repeat
                            // editor over this detail, which
                            // stays open underneath.
                            onEditDefinition()
                        } else {
                            dismiss()
                            // Let this sheet close before the caller presents the
                            // definition editor.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                onEditDefinition()
                            }
                        }
                    } label: {
                        Label("繰り返し設定を編集", systemImage: "repeat")
                    }
                    .disabled(validationMessage != nil)
                    }
                    if card.occurrence.hasOverrides {
                        Button {
                            onResetOverrides?()
                            dismiss()
                        } label: {
                            Label("繰り返し設定に戻す",
                                  systemImage: "arrow.uturn.backward")
                        }
                    }
                    }
                }
                // Making a new task from this one, saving
                // it as a template, or sending it as an
                // add-task link, without leaving the detail.
                // Unsaved changes are saved first so the new
                // task / template / link carries the values
                // on screen; the caller then presents over
                // this detail.
                if mode == .editOccurrence {
                    Section {
                        if let onCreateNewTask {
                            Button {
                                if hasUnsavedChanges { saveAll() }
                                onCreateNewTask()
                            } label: {
                                Label(taskReuseButtonTitle(
                                        repeatKind: card.definition.repeatKind),
                                      systemImage: "plus.circle")
                            }
                        }
                        if let onSaveTemplate {
                            Button {
                                if hasUnsavedChanges { saveAll() }
                                onSaveTemplate()
                            } label: {
                                Label("テンプレートに保存",
                                      systemImage: "doc.on.doc")
                            }
                        }
                        Button {
                            sendTask()
                        } label: {
                            Label("タスクを送る",
                                  systemImage: "paperplane")
                        }
                    }
                    .disabled(validationMessage != nil)
                }
    }
}

/// The system share sheet for the add-task link, presented
/// after 「タスクを送る」 has saved any unsaved changes.
/// `ShareLink` cannot run that save on tap, so the link
/// is handed to `UIActivityViewController` directly; the
/// item is the link text alone, which LINE sends as a
/// tappable link and AirDrop carries as text.
private struct TaskLinkShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(
        context: Context
    ) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}

/// Editor sequence opened from the normal or future list.
/// The item order is the snapshot taken when the editor was
/// opened, so filtering or sorting changes behind the sheet
/// do not change where previous/next goes.
struct TaskOccurrenceNavigationView: View {
    @State private var items: [TaskEditNavigationItem]
    let navigationEnabled: Bool
    var taskTags: [String] = []
    let onSaveMemo: (TaskCardData, String) -> Void
    var onPause: ((TaskCardData) -> Void)? = nil
    var onPostpone: ((TaskCardData) -> Void)? = nil
    let onEditDefinition: (TaskCardData) -> Void
    var canEditDefinition: (TaskCardData) -> Bool = { _ in false }
    var onSaveEdit: ((TaskCardData, String, [String], Bool, Int, Int,
                      Int?, TaskDeadlineKind, Int?, Int?, Bool,
                      String, String, Date?) -> TaskCardData?)? = nil
    var onResetOverrides: ((TaskCardData) -> Void)? = nil
    var onSaveActualTiming:
        ((TaskCardData, Date?, Date?) -> Void)? = nil
    var onReopen: ((TaskCardData) -> Void)? = nil
    var onDeleteOccurrence: ((TaskCardData) -> Void)? = nil
    /// The latest repeat definition behind a card, when it
    /// can still be edited (never the card's frozen copy).
    /// Together with `definitionEditor`, this keeps the
    /// detail open and sheets the repeat editor over it;
    /// without them, `onEditDefinition` keeps its old
    /// close-and-hand-over behaviour.
    var editableDefinition: (TaskCardData) -> TaskDefinition? = { _ in nil }
    /// Builds the repeat editor for a definition, with the
    /// notice to show and the callback its 「タスクを作成」
    /// hands the saved definition to.
    var definitionEditor:
        ((TaskDefinition, String?,
          @escaping (TaskDefinition) -> Void) -> AnyView)? = nil
    /// Builds the 流用 screen for a card,
    /// sheeted over the detail.
    var newTaskCreator: ((TaskCardData) -> AnyView)? = nil
    /// Saves a template from the detail, through the shared
    /// alert with the card's effective values.
    var onSaveTemplate: ((String, TaskDefinition) -> Void)? = nil
    /// Creates one occurrence by hand from the repeat
    /// editor's 「タスクを作成」, and returns the message
    /// saying which list it went into.
    var onCreateOccurrence:
        ((TaskDefinition, TaskOccurrenceEditValues) -> String?)? = nil

    @State private var index: Int
    /// Repeat editor sheeted over the detail.
    @State private var definitionEditRequest:
        DefinitionEditRequest?
    /// Manual creation sheeted over the detail, from the
    /// repeat editor's 「タスクを作成」.
    @State private var creatingDefinition: TaskDefinition?
    /// New-task creation sheeted over the detail.
    @State private var newTaskCard: TaskCardData?
    @State private var templateSaveDefinition: TaskDefinition?
    @State private var shareLinkText: String?
    @State private var showingSendUnavailable = false
    @State private var message: String?

    private struct DefinitionEditRequest: Identifiable {
        let id = UUID()
        let definition: TaskDefinition
        let notice: String?
    }

    init(items: [TaskEditNavigationItem],
         initialIndex: Int,
         navigationEnabled: Bool,
         taskTags: [String] = [],
         onSaveMemo: @escaping (TaskCardData, String) -> Void,
         onPause: ((TaskCardData) -> Void)? = nil,
         onPostpone: ((TaskCardData) -> Void)? = nil,
         onEditDefinition: @escaping (TaskCardData) -> Void,
         canEditDefinition: @escaping (TaskCardData) -> Bool = { _ in false },
         onSaveEdit: ((TaskCardData, String, [String], Bool, Int, Int,
                       Int?, TaskDeadlineKind, Int?, Int?, Bool,
                       String, String, Date?) -> TaskCardData?)? = nil,
         onResetOverrides: ((TaskCardData) -> Void)? = nil,
         onSaveActualTiming:
            ((TaskCardData, Date?, Date?) -> Void)? = nil,
         onReopen: ((TaskCardData) -> Void)? = nil,
         onDeleteOccurrence: ((TaskCardData) -> Void)? = nil,
         editableDefinition: @escaping (TaskCardData)
            -> TaskDefinition? = { _ in nil },
         definitionEditor: ((TaskDefinition, String?,
                             @escaping (TaskDefinition) -> Void)
                            -> AnyView)? = nil,
         newTaskCreator: ((TaskCardData) -> AnyView)? = nil,
         onSaveTemplate: ((String, TaskDefinition) -> Void)? = nil,
         onCreateOccurrence: ((TaskDefinition,
                               TaskOccurrenceEditValues)
                              -> String?)? = nil) {
        _items = State(initialValue: items)
        self.navigationEnabled = navigationEnabled
        self.taskTags = taskTags
        self.onSaveMemo = onSaveMemo
        self.onPause = onPause
        self.onPostpone = onPostpone
        self.onEditDefinition = onEditDefinition
        self.canEditDefinition = canEditDefinition
        self.onSaveEdit = onSaveEdit
        self.onResetOverrides = onResetOverrides
        self.onSaveActualTiming = onSaveActualTiming
        self.onReopen = onReopen
        self.onDeleteOccurrence = onDeleteOccurrence
        self.editableDefinition = editableDefinition
        self.definitionEditor = definitionEditor
        self.newTaskCreator = newTaskCreator
        self.onSaveTemplate = onSaveTemplate
        self.onCreateOccurrence = onCreateOccurrence
        _index = State(initialValue: min(
            max(initialIndex, 0), max(items.count - 1, 0)))
    }

    private var navigationContext: TaskEditNavigationContext? {
        guard navigationEnabled, !items.isEmpty else { return nil }
        return TaskEditNavigationContext(
            index: index, count: items.count) { direction in
            let destination = index + direction
            guard items.indices.contains(destination) else { return }
            index = destination
        }
    }

    /// The card as last saved in this sequence. The detail
    /// saves unsaved changes before 流用 /
    /// 「テンプレートに保存」, and that save replaces the
    /// item here, so reading the card back from `items`
    /// carries the values just saved instead of the
    /// opening snapshot.
    private func currentCard(id: UUID) -> TaskCardData? {
        for item in items {
            if case .card(let card) = item, card.id == id {
                return card
            }
        }
        return nil
    }

    var body: some View {
        Group {
            if items.indices.contains(index) {
                editor(for: items[index])
                    .id(items[index].id)
            }
        }
        // Sheets over the detail: the detail itself is never
        // closed for the repeat editor, manual creation, a
        // new task, or template saving.
        .sheet(item: $definitionEditRequest) { request in
            if let definitionEditor {
                definitionEditor(
                    request.definition, request.notice
                ) { saved in
                    creatingDefinition = saved
                }
            }
        }
        .sheet(item: $creatingDefinition) { definition in
            TaskManualCreationView(
                definition: definition,
                taskTags: taskTags,
                onCreate: { values in
                    let result = onCreateOccurrence?(
                        definition, values)
                    message = result
                    return result
                })
        }
        .sheet(item: $newTaskCard) { card in
            if let newTaskCreator {
                newTaskCreator(card)
            }
        }
        .taskTemplateSaveAlert(
            definition: $templateSaveDefinition,
            onSave: onSaveTemplate)
        .alert("毎日ちょっとずつ", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    /// The definition to edit in a sheet over the detail,
    /// when both the editor builder and an editable latest
    /// definition exist. Nil keeps the old hand-over.
    private func innerEditableDefinition(
        for card: TaskCardData
    ) -> TaskDefinition? {
        guard definitionEditor != nil else { return nil }
        return editableDefinition(card)
    }

    // Split out of `editor(for:)` so this closure
    // type-checks on its own, apart from the editor's
    // other callbacks.
    private func actualTimingSaver(
        for card: TaskCardData
    ) -> ((Date?, Date?) -> Void)? {
        guard let save = onSaveActualTiming else { return nil }
        return { (rawStartedAt: Date?, rawCompletedAt: Date?) in
            let startedAt =
                optionalDateWithSecondsZeroed(rawStartedAt)
            let completedAt =
                optionalDateWithSecondsZeroed(rawCompletedAt)
            save(card, startedAt, completedAt)
            // Keep this sequence's card in step,
            // so coming back shows the saved
            // actual times, not the opening ones.
            if let savedIndex = items.firstIndex(
                where: {
                    if case .card(let itemCard) = $0 {
                        return itemCard.id == card.id
                    }
                    return false
                }),
               case .card(var saved) =
                   items[savedIndex] {
                if saved.isCompleted {
                    saved.occurrence
                        .actualStartedAt = startedAt
                    saved.occurrence.completedAt =
                        completedAt
                    saved.occurrence.actualSeconds =
                        editedActualSeconds(
                            startedAt: startedAt,
                            completedAt: completedAt)
                } else if saved.isPending,
                          let startedAt {
                    saved.occurrence.applyStart(
                        at: startedAt)
                }
                items[savedIndex] = .card(saved)
            }
        }
    }

    @ViewBuilder
    private func editor(for item: TaskEditNavigationItem) -> some View {
        switch item {
        case .card(let card):
            TaskOccurrenceEditView(
                card: card,
                onSaveMemo: { memo in onSaveMemo(card, memo) },
                onPause: onPause.map { pause in { pause(card) } },
                onPostpone: onPostpone.map { postpone in
                    { postpone(card) }
                },
                onEditDefinition: {
                    if let latest = innerEditableDefinition(
                        for: card) {
                        // The editor shows the latest repeat
                        // settings over this detail; saving
                        // does not rewrite a completed
                        // occurrence.
                        definitionEditRequest =
                            DefinitionEditRequest(
                                definition: latest,
                                notice: card.isCompleted
                                    ? "今の繰り返し設定を表示しています。完了したタスクには反映されません。"
                                    : nil)
                    } else {
                        onEditDefinition(card)
                    }
                },
                canEditDefinition: canEditDefinition(card)
                    || innerEditableDefinition(for: card) != nil,
                taskTags: taskTags,
                onSaveEdit: { text, tags, hasStartTime, hour, minute,
                              estimateMinutes, deadlineKind,
                              deadlineHour, deadlineMinute, autoExpire,
                              memo, shortcutName, effectiveDay in
                    if let saved = onSaveEdit?(
                        card, text, tags, hasStartTime, hour, minute,
                        estimateMinutes, deadlineKind, deadlineHour,
                        deadlineMinute, autoExpire, memo,
                        shortcutName, effectiveDay),
                       let savedIndex = items.firstIndex(where: {
                           if case .card(let itemCard) = $0 {
                               return itemCard.id == saved.id
                           }
                           return false
                       }) {
                        // Coming back to this task must show the
                        // saved values, not the opening snapshot.
                        items[savedIndex] = .card(saved)
                    }
                },
                onResetOverrides: onResetOverrides.map { reset in
                    { reset(card) }
                },
                onSaveActualTiming:
                    actualTimingSaver(for: card),
                onReopen: onReopen.map { reopen in
                    { reopen(card) }
                },
                onDeleteOccurrence: onDeleteOccurrence.map {
                    delete in { delete(card) }
                },
                navigationContext: navigationContext,
                onCreateNewTask: newTaskCreator == nil ? nil : {
                    // The detail saved any unsaved changes
                    // before calling this, so the item here
                    // already carries them.
                    newTaskCard = currentCard(id: card.id) ?? card
                },
                onSaveTemplate: onSaveTemplate == nil ? nil : {
                    let current = currentCard(id: card.id) ?? card
                    templateSaveDefinition = current
                        .definitionWithEffectiveValues(
                            validTags: taskTags)
                },
                opensDefinitionEditorInPlace:
                    innerEditableDefinition(for: card) != nil)
        case .preview(let entry):
            // Display-only synthetic card. It is never saved,
            // so moving through previews creates no task.
            TaskOccurrenceEditView(
                card: TaskCardData(
                    occurrence: TaskOccurrence(
                        definitionID: entry.definition.id,
                        scheduledDay: entry.day),
                    definition: entry.definition),
                onSaveMemo: { _ in },
                onEditDefinition: {},
                taskTags: taskTags,
                mode: .preview,
                navigationContext: navigationContext)
        }
    }
}

// MARK: - Future / repeating task list

/// 「タスクを作成」: creates one occurrence of a repeat by
/// hand. It is the occurrence editor in creation mode,
/// starting from the repeat's values with today's date, so
/// the fields, validation and layout are exactly the ones
/// 「今回分を編集」 uses; only the entered values are handed
/// back, and the repeat itself is not changed by them.
struct TaskManualCreationView: View {
    let definition: TaskDefinition
    var taskTags: [String] = []
    /// The card this creation was started from, when it was
    /// started from an existing occurrence (「新規タスクを
    /// 作成」 on a repeating task). The fields then start
    /// from that card's effective values — extra memo and
    /// photo included, a deleted tag dropped — while the
    /// created occurrence still belongs to `definition`
    /// (the latest repeat) and the date starts at the
    /// logical today.
    var sourceCard: TaskCardData? = nil
    /// Creates the occurrence and returns the message saying
    /// which list it went into.
    let onCreate: (TaskOccurrenceEditValues) -> String?

    private var today: Date {
        DayBoundary.current.logicalDate(for: Date())
    }

    /// The values the fields start from: the source card's
    /// effective values, or the repeat's own.
    private var initialValues: EffectiveTaskValues {
        sourceCard?.effective
            ?? EffectiveTaskValues(definition: definition)
    }

    /// The creation screen's initial date: the actual
    /// calendar date of today's logical day at the initial
    /// start time, so creating without touching the date
    /// makes today's task even when the start time is before
    /// the day boundary.
    private var initialCalendarDay: Date {
        DayBoundary.current.calendarDay(
            logicalDay: today,
            hasStartTime: initialValues.hasStartTime,
            hour: initialValues.hour, minute: initialValues.minute)
    }

    private var placeholder: TaskOccurrence {
        guard let sourceCard else {
            return TaskOccurrence(
                definitionID: definition.id,
                scheduledDay: today,
                isManuallyCreated: true)
        }
        // Seed every field through the placeholder's
        // overrides, so the editor shows the source card's
        // effective values (and its photo) while the repeat
        // behind it stays the latest definition. A tag that
        // no longer exists is dropped, not revived.
        let values = sourceCard.effective
        return TaskOccurrence(
            definitionID: definition.id,
            scheduledDay: today,
            overrideText: values.text,
            overrideTags: TaskTags.ordered(
                values.tags.filter { taskTags.contains($0) },
                by: taskTags),
            overrideHasStartTime: values.hasStartTime,
            overrideHour: values.hour,
            overrideMinute: values.minute,
            overrideEstimateSet: true,
            overrideEstimateMinutes: values.estimateMinutes,
            overrideDeadlineSet: true,
            overrideDeadlineKindRaw: values.deadlineKind == .none
                ? nil : values.deadlineKind.rawValue,
            overrideDeadlineHour: values.deadlineHour,
            overrideDeadlineMinute: values.deadlineMinute,
            overrideAutoExpire: values.autoExpires,
            isManuallyCreated: true,
            overrideMemo: values.memo,
            overrideShortcutName: values.shortcutName ?? "",
            overridePhotoSet: true,
            overridePhotoFileName: values.photoFileName)
    }

    var body: some View {
        TaskOccurrenceEditView(
            card: TaskCardData(occurrence: placeholder,
                               definition: definition),
            onSaveMemo: { _ in },
            onEditDefinition: {},
            taskTags: taskTags,
            onSaveEdit: { text, tags, hasStartTime, hour, minute,
                          estimate, deadlineKind, deadlineHour,
                          deadlineMinute, autoExpire, memo,
                          shortcutName, day in
                _ = onCreate((
                    text: text, tags: tags, hasStartTime: hasStartTime,
                    hour: hour, minute: minute,
                    estimateMinutes: estimate,
                    deadlineKind: deadlineKind,
                    deadlineHour: deadlineHour,
                    deadlineMinute: deadlineMinute,
                    autoExpire: autoExpire, memo: memo,
                    shortcutName: shortcutName,
                    effectiveDay: day))
            },
            mode: .createFromRepeat,
            creationTitle: sourceCard == nil
                ? nil
                : taskReuseScreenTitle(
                    repeatKind: definition.repeatKind),
            initialDay: initialCalendarDay)
    }
}

/// 流用 from an existing card. When the
/// latest definition behind the card still repeats, this is
/// the manual creation screen for that repeat, starting
/// from the card's effective values on the logical today.
/// Otherwise (a one-off task, or no latest definition
/// because it was deleted) it is the add-task screen
/// seeded with a draft of the card, repeat settings kept,
/// saved as a brand-new definition through
/// `onSaveDefinition`.
struct TaskCreateFromCardView: View {
    let card: TaskCardData
    let latestDefinition: TaskDefinition?
    var taskTags: [String] = []
    let onSaveDefinition: (TaskDefinition) -> Void
    var onCreateOccurrence:
        ((TaskDefinition, TaskOccurrenceEditValues) -> String?)? = nil

    /// Drafted once, so re-rendering never changes the new
    /// task's ID under the editor.
    private let draft: TaskDefinition

    init(card: TaskCardData,
         latestDefinition: TaskDefinition?,
         taskTags: [String] = [],
         onSaveDefinition: @escaping (TaskDefinition) -> Void,
         onCreateOccurrence: ((TaskDefinition,
                               TaskOccurrenceEditValues)
                              -> String?)? = nil) {
        self.card = card
        self.latestDefinition = latestDefinition
        self.taskTags = taskTags
        self.onSaveDefinition = onSaveDefinition
        self.onCreateOccurrence = onCreateOccurrence
        self.draft = card.draftDefinition(validTags: taskTags)
    }

    var body: some View {
        if let latestDefinition,
           latestDefinition.repeatKind != .once {
            TaskManualCreationView(
                definition: latestDefinition,
                taskTags: taskTags,
                sourceCard: card,
                onCreate: { values in
                    onCreateOccurrence?(latestDefinition, values)
                })
        } else {
            TaskDefinitionEditView(
                definition: draft,
                taskTags: taskTags,
                onSave: onSaveDefinition,
                isNewDraft: true)
        }
    }
}

/// The one ordering of the future-task list, shared by the
/// real future occurrences, the repeat previews, and the
/// merged display: day order first, then within a day the
/// ones with a start time by their real start moment (the
/// day-boundary aware moment, so 23:00 comes before the
/// next 2:00 when the boundary is 4:00), then the ones
/// without a start time, and equal keys keep name order.
/// Elements whose whole key compares equal keep their input
/// order (Swift's sort is stable).
struct FutureTaskSortKey {
    let day: Date
    let start: Date?
    let text: String

    static func sorted<T>(
        _ items: [T], key: (T) -> FutureTaskSortKey
    ) -> [T] {
        items
            .map { (item: $0, key: key($0)) }
            .sorted { lhs, rhs in
                if lhs.key.day != rhs.key.day {
                    return lhs.key.day < rhs.key.day
                }
                switch (lhs.key.start, rhs.key.start) {
                case let (left?, right?):
                    if left != right { return left < right }
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    break
                }
                return lhs.key.text < rhs.key.text
            }
            .map { $0.item }
    }
}

/// One scheduled future occurrence of a repeat, shown in the
/// future-task list as a preview. It is not a real task yet.
struct TaskRepeatPreviewEntry: Identifiable {
    let definition: TaskDefinition
    let day: Date
    var id: String {
        "\(definition.id.uuidString)-\(day.timeIntervalSince1970)"
    }
}

/// One list screen shared by the future-task list and the
/// repeating-task list, opened from the two icons in the bottom
/// row. The future list shows only independent occurrences
/// dated tomorrow or later (a one-off task, a date-moved
/// occurrence, or one created by hand from a repeat); repeat
/// schedules themselves live only in the repeating list. Rows,
/// editors, template saving and the long-press / swipe
/// operations are shared parts.
struct TaskDefinitionListView: View {
    enum Kind {
        case past
        case future
        case repeating

        var title: String {
            switch self {
            case .past: return "過去のタスク"
            case .future: return "未来のタスク"
            case .repeating: return "繰り返しタスク"
            }
        }

        var emptyText: String {
            switch self {
            case .past: return "過去のタスクはありません"
            case .future: return "未来のタスクはありません"
            case .repeating: return "繰り返しタスクはありません"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    let kind: Kind
    /// Repeating definitions (repeating list only).
    var definitions: [TaskDefinition] = []
    /// Independent future occurrences (future list only).
    var futureCards: [TaskCardData] = []
    /// One-off tasks taken out of today's targets with
    /// 「また今度」 today (future list only), shown in
    /// the 「また今度」 section below the preview
    /// conditions and above the day groups.
    var skippedTodayCards: [TaskCardData] = []
    /// Finished occurrences before the logical today
    /// (past list only), newest finished day first.
    var pastCards: [TaskCardData] = []
    var taskTags: [String] = []
    /// Subtitle under each definition name.
    let subtitle: (TaskDefinition) -> String
    let onSaveDefinition: (TaskDefinition) -> Void
    /// Save for 「繰り返しタスクを送る」 in the editor
    /// opened from this list; see the editor's
    /// `onSaveForSend`.
    var onSaveDefinitionForSend:
        ((TaskDefinition,
          @escaping (TaskDefinition?) -> Void) -> Void)? = nil
    let onDeleteDefinition: (TaskDefinition) -> Void
    var onSaveTemplate: ((String, TaskDefinition) -> Void)? = nil
    /// Repeating list only: end (false) / resume (true) the repeat.
    var onSetRepeatEnabled: ((TaskDefinition, Bool) -> Void)? = nil
    /// Creates one occurrence by hand from a repeat and
    /// returns the message saying which list it went into.
    /// Used by both the long-press menu and 「タスクを作成」
    /// in the repeat editor, through the same creation screen.
    var onCreateTaskOccurrence:
        ((TaskDefinition, TaskOccurrenceEditValues) -> String?)? = nil
    /// Future list only: edit an independent future occurrence.
    var onEditOccurrence:
        ((TaskCardData, [TaskEditNavigationItem]) -> Void)? = nil
    /// Future list only: delete an independent future occurrence.
    var onDeleteOccurrence: ((TaskCardData) -> Void)? = nil
    /// Future list only: 「今やる」 on a 「また今度」
    /// section row, putting the task back into
    /// today's targets.
    var onUndoSkip: ((TaskCardData) -> Void)? = nil
    /// Future list only: scheduled repeat occurrences to
    /// preview, computed by the caller for the chosen days.
    var previewEntries: [TaskRepeatPreviewEntry] = []
    /// Future list only: whether the repeat preview is shown.
    var showPreview: Binding<Bool> = .constant(false)
    /// Future list only: how many days of preview to show.
    var previewDays: Binding<Int> =
        .constant(FutureRepeatPreviewSettings.defaultDays)
    /// Future list only: first preview day. Not stored;
    /// the caller resets it to the logical tomorrow every
    /// time the list opens.
    var previewStartDay: Binding<Date> =
        .constant(FutureRepeatPreviewSettings.defaultStartDay())
    /// Builds the occurrence detail for a past / future row.
    /// When set, tapping or editing a row sheets the detail
    /// over this list instead of closing the list and handing
    /// over through `onEditOccurrence`.
    var occurrenceEditor:
        ((TaskCardData, [TaskEditNavigationItem]) -> AnyView)? = nil
    /// Builds the 流用 screen for a past /
    /// future row's long-press menu, sheeted over this list.
    var newTaskCreator: ((TaskCardData) -> AnyView)? = nil

    @State private var editingDefinition: TaskDefinition?
    @State private var creatingDefinition: TaskDefinition?
    @State private var templateSaveDefinition: TaskDefinition?
    @State private var message: String?
    @State private var shareLinkText: String?
    @State private var showingSendUnavailable = false
    /// Occurrence detail sheeted over this list.
    @State private var occurrenceEditRequest:
        OccurrenceEditRequest?
    /// New-task creation sheeted over this list.
    @State private var newTaskCard: TaskCardData?

    private struct OccurrenceEditRequest: Identifiable {
        let id = UUID()
        let card: TaskCardData
        let items: [TaskEditNavigationItem]
    }
    /// Repeating list only; always starts off each time the
    /// list is opened, so period-ended repeats stay hidden
    /// until asked for.
    @State private var showEndedOnly = false
    /// Past list only. The range is not remembered: every
    /// opening starts from the seven days ending yesterday
    /// (logical days), newest first in the labels.
    @State private var pastRangeStart: Date = {
        let today = DayBoundary.current.logicalDate(for: Date())
        return Calendar.current.date(
            byAdding: .day, value: -1, to: today) ?? today
    }()
    @State private var pastRangeEnd: Date = {
        let today = DayBoundary.current.logicalDate(for: Date())
        return Calendar.current.date(
            byAdding: .day, value: -7, to: today) ?? today
    }()
    /// Past detail conditions. State only: none of these is
    /// remembered for the next opening.
    @State private var showsPastDetailConditions = false
    @State private var pastTagFilter: String? = nil
    @State private var pastNameQuery = ""
    @State private var pastEstimateOverrunEnabled = false
    /// +1 / -1 for the 目安超過 threshold.
    @State private var pastEstimateOverrunSign = 1
    @State private var pastEstimateOverrunHours = 0
    @State private var pastEstimateOverrunMinutes = 0
    @State private var pastEstimateOverrunSeconds = 0

    var body: some View {
        NavigationStack {
            Group {
                if kind == .repeating && definitions.isEmpty {
                    ContentUnavailableView(
                        kind.emptyText, systemImage: "repeat")
                } else {
                    List {
                        if kind == .past {
                            pastFilterSection
                            if pastGroups.isEmpty {
                                Section {
                                    Text(kind.emptyText)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ForEach(pastGroups) { group in
                                    Section {
                                        ForEach(group.cards) { card in
                                            pastRow(card)
                                        }
                                    } header: {
                                        ListSectionHeaderView(
                                            title: ListDayTitle.text(for: group.day),
                                            count: group.cards.count)
                                    }
                                }
                            }
                        } else if kind == .future {
                            Section {
                                Toggle("繰り返しの作成予定を表示",
                                       isOn: showPreview)
                                if showPreview.wrappedValue {
                                    HStack(spacing: 8) {
                                        Text("開始日")
                                        DatePicker(
                                            "",
                                            selection: previewStartDay,
                                            in: FutureRepeatPreviewSettings
                                                .defaultStartDay()...,
                                            displayedComponents: .date)
                                            .labelsHidden()
                                        Spacer(minLength: 8)
                                        Picker("日数",
                                               selection: previewDays) {
                                            ForEach(
                                                FutureRepeatPreviewSettings.choices,
                                                id: \.self) { days in
                                                Text("\(days)日").tag(days)
                                            }
                                        }
                                        .tint(.primary)
                                        .fixedSize()
                                    }
                                }
                            }
                            if !skippedTodayCards.isEmpty {
                                Section {
                                    ForEach(skippedTodayCards) {
                                        card in
                                        skippedTodayRow(card)
                                    }
                                } header: {
                                    ListSectionHeaderView(
                                        title: SkipActionWording
                                            .title,
                                        count: skippedTodayCards
                                            .count)
                                }
                            }
                            if futureCards.isEmpty
                                && visiblePreview.isEmpty
                                && skippedTodayCards.isEmpty {
                                Section {
                                    Text(kind.emptyText)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ForEach(futureGroups) { group in
                                    Section {
                                        ForEach(group.rows) { row in
                                            futureRow(row)
                                        }
                                    } header: {
                                        ListSectionHeaderView(
                                            title: ListDayTitle.text(for: group.day),
                                            count: group.rows.count)
                                    }
                                }
                            }
                        } else {
                            Section {
                                Toggle("期間終了だけ表示",
                                       isOn: $showEndedOnly)
                            }
                            if repeatGroups.isEmpty {
                                Section {
                                    Text(showEndedOnly
                                         ? "期間が終了した繰り返しはありません"
                                         : kind.emptyText)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            ForEach(repeatGroups) { group in
                                Section {
                                    ForEach(group.definitions) { definition in
                                        definitionRow(definition)
                                    }
                                } header: {
                                    ListSectionHeaderView(
                                        title: group.title,
                                        count: group.definitions.count)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(item: $editingDefinition) { definition in
                TaskDefinitionEditView(
                    definition: definition,
                    taskTags: taskTags,
                    onSave: { updated in onSaveDefinition(updated) },
                    onDelete: { onDeleteDefinition(definition) },
                    onCreateTask: onCreateTaskOccurrence == nil
                        ? nil
                        : { saved in creatingDefinition = saved },
                    onSaveForSend: onSaveDefinitionForSend)
            }
            .sheet(item: $creatingDefinition) { definition in
                TaskManualCreationView(
                    definition: definition,
                    taskTags: taskTags,
                    onCreate: { values in
                        let result = onCreateTaskOccurrence?(
                            definition, values)
                        message = result
                        return result
                    })
            }
            .sheet(item: $occurrenceEditRequest) { request in
                if let occurrenceEditor {
                    occurrenceEditor(request.card, request.items)
                }
            }
            .sheet(item: $newTaskCard) { card in
                if let newTaskCreator {
                    newTaskCreator(card)
                }
            }
            .taskTemplateSaveAlert(
                definition: $templateSaveDefinition,
                onSave: onSaveTemplate)
            .taskSendLinkPresentation(
                title: "繰り返しタスクを送れません",
                shareLinkText: $shareLinkText,
                showingUnavailable: $showingSendUnavailable)
            .alert("毎日ちょっとずつ", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("OK", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    // MARK: Past list

    private var pastRangeFilter: DateRangeFilter {
        DateRangeFilter(first: pastRangeStart,
                        second: pastRangeEnd)
    }

    private var pastCardsInRange: [TaskCardData] {
        pastCards.filter { card in
            guard let day = card.occurrence.finishedDay
            else { return false }
            return pastRangeFilter.contains(day: day)
        }
    }

    /// Tags present in the chosen range, deleted tags and
    /// 「タグなし」 included, in first-appearance order.
    private var pastTagOptions: [String] {
        var options: [String] = []
        for card in pastCardsInRange {
            // Every tag on the past task is a choice,
            // and a tagless past task offers 「タグなし」
            // (the empty name) as its own choice.
            let names = card.effective.tags.isEmpty
                ? [""] : card.effective.tags
            for tag in names where !options.contains(tag) {
                options.append(tag)
            }
        }
        return options
    }

    /// The 目安超過 threshold in seconds, or nil while the
    /// condition is off (everything passes).
    private var pastEstimateOverrunThreshold: Int? {
        guard pastEstimateOverrunEnabled else { return nil }
        return pastEstimateOverrunSign
            * (pastEstimateOverrunHours * 3600
               + pastEstimateOverrunMinutes * 60
               + pastEstimateOverrunSeconds)
    }

    /// How many detail conditions are active: tag, name
    /// search, and 目安超過. The period itself is not a
    /// detail condition.
    private var pastDetailConditionCount: Int {
        var count = 0
        if pastTagFilter != nil { count += 1 }
        if !pastNameQuery.trimmingCharacters(
            in: .whitespacesAndNewlines).isEmpty { count += 1 }
        if pastEstimateOverrunEnabled { count += 1 }
        return count
    }

    /// 「条件を消す」: tag, search and 目安超過 off, and the
    /// period back to the seven days ending yesterday.
    private func clearPastConditions() {
        pastTagFilter = nil
        pastNameQuery = ""
        pastEstimateOverrunEnabled = false
        pastEstimateOverrunSign = 1
        pastEstimateOverrunHours = 0
        pastEstimateOverrunMinutes = 0
        pastEstimateOverrunSeconds = 0
        let today = DayBoundary.current.logicalDate(for: Date())
        pastRangeStart = Calendar.current.date(
            byAdding: .day, value: -1, to: today) ?? today
        pastRangeEnd = Calendar.current.date(
            byAdding: .day, value: -7, to: today) ?? today
    }

    private var filteredPastCards: [TaskCardData] {
        let query = pastNameQuery.trimmingCharacters(
            in: .whitespacesAndNewlines)
        let threshold = pastEstimateOverrunThreshold
        return pastCardsInRange.filter { card in
            (pastTagFilter == nil
             || (pastTagFilter == ""
                 ? card.effective.tags.isEmpty
                 : card.effective.tags.contains(
                     pastTagFilter ?? "")))
            && (query.isEmpty
                || card.effective.text
                    .localizedCaseInsensitiveContains(query))
            && card.matchesEstimateOverrun(
                thresholdSeconds: threshold)
        }
    }

    /// Opens a past / future row's detail: sheeted over
    /// this list when the caller builds it, otherwise the
    /// old close-and-hand-over through `onEditOccurrence`.
    private func openOccurrence(
        _ card: TaskCardData,
        items: [TaskEditNavigationItem]
    ) {
        if occurrenceEditor != nil {
            occurrenceEditRequest = OccurrenceEditRequest(
                card: card, items: items)
        } else {
            onEditOccurrence?(card, items)
        }
    }

    private struct PastGroup: Identifiable {
        let day: Date
        let cards: [TaskCardData]
        var id: Date { day }
    }

    private var pastGroups: [PastGroup] {
        var groups: [PastGroup] = []
        for card in filteredPastCards {
            guard let day = card.occurrence.finishedDay
            else { continue }
            let start = Calendar.current.startOfDay(for: day)
            if let last = groups.last, last.day == start {
                groups[groups.count - 1] = PastGroup(
                    day: start, cards: last.cards + [card])
            } else {
                groups.append(PastGroup(day: start, cards: [card]))
            }
        }
        return groups
    }

    private var pastFilterSection: some View {
        Section {
            DateRangeFilterRow(first: $pastRangeStart,
                               second: $pastRangeEnd) {
                Button {
                    withAnimation {
                        showsPastDetailConditions.toggle()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(pastDetailConditionCount > 0
                             ? "詳細条件 \(pastDetailConditionCount)"
                             : "詳細条件")
                            .lineLimit(1)
                        Image(systemName: showsPastDetailConditions
                              ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(pastDetailConditionCount > 0
                    ? "詳細条件、\(pastDetailConditionCount)件有効"
                    : "詳細条件")
            }
            if showsPastDetailConditions {
                Picker("タグ", selection: $pastTagFilter) {
                    Text("すべて").tag(String?.none)
                    ForEach(pastTagOptions, id: \.self) { tag in
                        Text(tag.isEmpty ? "タグなし" : tag)
                            .tag(String?.some(tag))
                    }
                }
                ListSearchFieldRow(placeholder: "名前で検索",
                                   query: $pastNameQuery)
                Toggle("目安超過で絞る",
                       isOn: $pastEstimateOverrunEnabled)
                if pastEstimateOverrunEnabled {
                    // Sign and 時:分:秒 wheels, slid up and
                    // down. +00:00:00 means over the estimate
                    // at all; a negative value also keeps
                    // tasks that finished a little early.
                    HStack(spacing: 0) {
                        Picker("符号",
                               selection: $pastEstimateOverrunSign) {
                            Text("+").tag(1)
                            Text("-").tag(-1)
                        }
                        .pickerStyle(.wheel)
                        .frame(width: 44, height: 96)
                        .clipped()
                        Picker("時",
                               selection: $pastEstimateOverrunHours) {
                            ForEach(0...24, id: \.self) { value in
                                Text(String(format: "%02d", value))
                                    .tag(value)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(width: 52, height: 96)
                        .clipped()
                        Text(":").foregroundStyle(.secondary)
                        Picker("分",
                               selection: $pastEstimateOverrunMinutes) {
                            ForEach(0...59, id: \.self) { value in
                                Text(String(format: "%02d", value))
                                    .tag(value)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(width: 52, height: 96)
                        .clipped()
                        Text(":").foregroundStyle(.secondary)
                        Picker("秒",
                               selection: $pastEstimateOverrunSeconds) {
                            ForEach(0...59, id: \.self) { value in
                                Text(String(format: "%02d", value))
                                    .tag(value)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(width: 52, height: 96)
                        .clipped()
                        Spacer(minLength: 0)
                    }
                    .labelsHidden()
                    Text("目安よりこの時間以上かかった完了タスクだけを表示します。+00:00:00は目安を超えたもの全部です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("条件を消す", role: .destructive) {
                    clearPastConditions()
                }
            }
        }
    }

    private func pastSubtitle(_ card: TaskCardData) -> String {
        let status: String
        switch card.occurrence.status {
        case .completed: status = "完了"
        case .skipped: status = SkipActionWording.title
        case .expired: status = "期限切れ"
        default: status = ""
        }
        var parts = [status]
        if let at = card.occurrence.operatedAt {
            parts.append(at.formatted(
                .dateTime.hour(.twoDigits(amPM: .omitted))
                    .minute(.twoDigits)))
        }
        if let estimateActual = card.estimateActualText {
            parts.append(estimateActual)
        }
        parts += card.effective.tags
        if let finished = card.occurrence.finishedDay {
            let scheduled = Calendar.current.startOfDay(
                for: card.occurrence.effectiveDay)
            if scheduled != Calendar.current.startOfDay(for: finished) {
                let c = Calendar.current.dateComponents(
                    [.month, .day], from: scheduled)
                parts.append("\(c.month ?? 1)/\(c.day ?? 1)分")
            }
        }
        return parts.filter { !$0.isEmpty }
            .joined(separator: "・")
    }

    @ViewBuilder
    private func pastRow(_ card: TaskCardData) -> some View {
        let row = Button {
            openOccurrence(
                card,
                items: filteredPastCards.map { .card($0) })
        } label: {
            ListRowContentView(text: card.effective.text,
                       subtitle: pastSubtitle(card),
                       isPreview: false)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 16,
                                  bottom: 4, trailing: 16))
        if newTaskCreator != nil || onSaveTemplate != nil {
            row.contextMenu {
                taskCreateAndTemplateMenuButtons(
                    showCreate: newTaskCreator != nil,
                    showTemplate: onSaveTemplate != nil,
                    repeatKind: card.definition.repeatKind,
                    onCreateNewTask: { newTaskCard = card },
                    onSaveTemplate: {
                        templateSaveDefinition = card
                            .definitionWithEffectiveValues(
                                validTags: taskTags)
                    })
            }
        } else {
            row
        }
    }

    /// Repeats whose period has ended (end day before the
    /// logical today). A future start day is not ended.
    private func isPeriodEnded(_ definition: TaskDefinition) -> Bool {
        guard let endDay = definition.endDay else { return false }
        let today = DayBoundary.current.logicalDate(for: Date())
        return Calendar.current.startOfDay(for: endDay) < today
    }

    private var visibleDefinitions: [TaskDefinition] {
        definitions.filter {
            showEndedOnly
                ? isPeriodEnded($0)
                : !isPeriodEnded($0)
        }
    }

    private var visiblePreview: [TaskRepeatPreviewEntry] {
        showPreview.wrappedValue ? previewEntries : []
    }

    private struct FutureGroup: Identifiable {
        let day: Date
        let rows: [FutureRow]
        var id: Date { day }
    }

    /// Future rows grouped by day, keeping the merged display
    /// order inside each date.
    private var futureGroups: [FutureGroup] {
        var groups: [FutureGroup] = []
        for row in futureRows {
            if let last = groups.last, last.day == row.day {
                groups[groups.count - 1] = FutureGroup(
                    day: last.day, rows: last.rows + [row])
            } else {
                groups.append(FutureGroup(day: row.day, rows: [row]))
            }
        }
        return groups
    }

    private enum FutureRow: Identifiable {
        case card(TaskCardData)
        case preview(TaskRepeatPreviewEntry)

        var id: String {
            switch self {
            case .card(let card): return "card-\(card.id.uuidString)"
            case .preview(let entry): return "preview-\(entry.id)"
            }
        }
        var day: Date {
            switch self {
            case .card(let card):
                return Calendar.current.startOfDay(
                    for: card.occurrence.effectiveDay)
            case .preview(let entry): return entry.day
            }
        }
        var text: String {
            switch self {
            case .card(let card): return card.effective.text
            case .preview(let entry): return entry.definition.text
            }
        }
        func sortKey(boundary: DayBoundary) -> FutureTaskSortKey {
            switch self {
            case .card(let card):
                return FutureTaskSortKey(
                    day: day,
                    start: card.effective.scheduledStartDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    text: text)
            case .preview(let entry):
                return FutureTaskSortKey(
                    day: day,
                    start: entry.definition.scheduledStartDate(
                        effectiveDay: entry.day, boundary: boundary),
                    text: text)
            }
        }
        var navigationItem: TaskEditNavigationItem {
            switch self {
            case .card(let card): return .card(card)
            case .preview(let entry): return .preview(entry)
            }
        }
    }

    /// Real future tasks and repeat previews merged in day
    /// order, so the schedule reads as one timeline.
    private var futureRows: [FutureRow] {
        let boundary = DayBoundary.current
        return FutureTaskSortKey.sorted(
            futureCards.map(FutureRow.card)
                + visiblePreview.map(FutureRow.preview)
        ) { $0.sortKey(boundary: boundary) }
    }

    /// The editor's previous/next sequence for this
    /// list, in display order: the 「また今度」 section
    /// first, then the future rows.
    private var futureNavigationItems:
        [TaskEditNavigationItem] {
        skippedTodayCards.map { .card($0) }
            + futureRows.map(\.navigationItem)
    }

    @ViewBuilder
    private func futureRow(_ row: FutureRow) -> some View {
        switch row {
        case .card(let card):
            futureCardRow(card, isSkippedToday: false)
        case .preview(let entry):
            Button {
                editingDefinition = entry.definition
            } label: {
                ListRowContentView(text: entry.definition.text,
                           subtitle: previewSubtitle(entry),
                           isPreview: true)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 4, leading: 16,
                                      bottom: 4, trailing: 16))
        }
    }

    /// One 「また今度」 section row: the same row as a
    /// future occurrence, with 「今やる」 added to its
    /// long-press menu.
    @ViewBuilder
    private func skippedTodayRow(
        _ card: TaskCardData
    ) -> some View {
        futureCardRow(card, isSkippedToday: true)
    }

    /// The one row for a real occurrence in this list,
    /// shared by the future rows and the 「また今度」
    /// section so editing, deletion and the subtitle
    /// cannot drift apart between them.
    @ViewBuilder
    private func futureCardRow(
        _ card: TaskCardData, isSkippedToday: Bool
    ) -> some View {
        Button {
            openOccurrence(
                card, items: futureNavigationItems)
        } label: {
            ListRowContentView(text: card.effective.text,
                       subtitle: futureCardSubtitle(card),
                       isPreview: false)
        }
        .buttonStyle(.plain)
        .contextMenu {
            futureCardMenu(
                card, isSkippedToday: isSkippedToday)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                openOccurrence(
                    card, items: futureNavigationItems)
            } label: {
                Label("編集", systemImage: "pencil")
            }
            .tint(.blue)
            Button(role: .destructive) {
                onDeleteOccurrence?(card)
            } label: {
                Label(card.definition.repeatKind == .once
                          ? "このタスクを削除" : "この回を削除",
                      systemImage: "trash")
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16,
                                  bottom: 4, trailing: 16))
    }

    private func previewSubtitle(_ entry: TaskRepeatPreviewEntry) -> String {
        let definition = entry.definition
        var parts = [entry.day.formatted(
            .dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits))]
        if definition.hasStartTimeValue {
            parts.append(definition.timeText)
        }
        parts.append("繰り返し予定")
        parts += definition.tags.map { "#\($0)" }
        return parts.joined(separator: "・")
    }

    private struct RepeatGroup: Identifiable {
        let title: String
        let order: [Int]
        let definitions: [TaskDefinition]
        var id: String { title }
    }

    /// Repeats grouped by kind and interval, with a divider
    /// bar per fine category (like 「月単位 間隔:3」), in
    /// ascending numeric order. One-off tasks never appear.
    private var repeatGroups: [RepeatGroup] {
        func weekdayOrder(_ weekday: Int) -> Int {
            // Monday first, Sunday last.
            weekday == 1 ? 7 : weekday - 1
        }
        func groupKey(
            _ definition: TaskDefinition
        ) -> (title: String, order: [Int])? {
            let interval = max(1, definition.intervalValue)
            switch definition.repeatKind {
            case .once:
                return nil
            case .daily:
                return ("日毎 毎日", [1, 1, 0])
            case .everyDays:
                return ("日毎 間隔:\(interval)",
                        [1, interval, 1])
            case .dayStyle:
                // 通常の日 first, then 休みの日; added
                // styles follow 休みの日.
                let order: [Int]
                switch definition.repeatStyleID {
                case DayKind.normal.rawValue:
                    order = [2, 0, 0]
                case DayKind.rest.rawValue:
                    order = [3, 0, 0]
                default:
                    order = [3, 0, 1]
                }
                return (taskDayStyleName(
                            styleID: definition.repeatStyleID)
                            ?? "過ごし方",
                        order)
            case .weekdays:
                return ("週単位 平日", [4, 1, 0])
            case .weekends:
                return ("週単位 土日", [4, 1, 1])
            case .weekly:
                let names = definition.weekdays.sorted {
                    weekdayOrder($0) < weekdayOrder($1)
                }.map { taskWeekdayLabel($0) + "曜日" }
                    .joined(separator: "・")
                let first = definition.weekdays
                    .map(weekdayOrder).min() ?? 0
                return ("週単位 \(names.isEmpty ? "曜日指定" : names)",
                        [4, 1, 2 + first])
            case .everyWeeks:
                return ("週単位 間隔:\(interval)",
                        [4, interval, 10])
            case .monthly, .monthlyWeekday, .monthlyDayStyle,
                 .monthlyLastDayStyle, .monthlyLastDay:
                return ("月単位 間隔:\(interval)",
                        [5, interval, 0])
            case .yearly:
                return ("年単位 間隔:\(interval)",
                        [6, interval, 0])
            }
        }
        func rowOrder(_ definition: TaskDefinition) -> [Int] {
            switch definition.repeatKind {
            case .monthly:
                return [0, definition.monthDay]
            case .monthlyWeekday:
                let weekday = definition.weekdays.sorted().first ?? 2
                return [1, definition.monthDay,
                        weekdayOrder(weekday)]
            case .monthlyDayStyle:
                return [2, definition.monthDay]
            case .monthlyLastDayStyle:
                // 通常の日's last day comes before the
                // other styles' last days.
                return [3, definition.repeatStyleID
                    == DayKind.normal.rawValue ? 0 : 1]
            case .monthlyLastDay:
                return [4, 0]
            case .yearly:
                return [definition.yearMonth ?? 1,
                        definition.monthDay]
            default:
                return [0, 0]
            }
        }
        var grouped: [String: RepeatGroup] = [:]
        for definition in visibleDefinitions {
            guard let key = groupKey(definition) else { continue }
            if let existing = grouped[key.title] {
                grouped[key.title] = RepeatGroup(
                    title: key.title, order: existing.order,
                    definitions: existing.definitions + [definition])
            } else {
                grouped[key.title] = RepeatGroup(
                    title: key.title, order: key.order,
                    definitions: [definition])
            }
        }
        return grouped.values.map { group in
            RepeatGroup(
                title: group.title, order: group.order,
                definitions: group.definitions.sorted {
                    let a = rowOrder($0), b = rowOrder($1)
                    if a != b { return a.lexicographicallyPrecedes(b) }
                    if $0.hour != $1.hour { return $0.hour < $1.hour }
                    if $0.minute != $1.minute {
                        return $0.minute < $1.minute
                    }
                    return $0.text < $1.text
                })
        }.sorted {
            if $0.order != $1.order {
                return $0.order.lexicographicallyPrecedes($1.order)
            }
            return $0.title < $1.title
        }
    }

    @ViewBuilder
    private func definitionRow(_ definition: TaskDefinition) -> some View {
        Button {
            editingDefinition = definition
        } label: {
            ListRowContentView(text: definition.text,
                       subtitle: subtitle(definition),
                       isPreview: false)
        }
        .buttonStyle(.plain)
        .contextMenu { definitionMenu(definition) }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                editingDefinition = definition
            } label: {
                Label("編集", systemImage: "pencil")
            }
            .tint(.blue)
            Button(role: .destructive) {
                onDeleteDefinition(definition)
            } label: {
                Label("繰り返し設定を削除", systemImage: "trash")
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16,
                                  bottom: 4, trailing: 16))
    }

    private func futureCardSubtitle(_ card: TaskCardData) -> String {
        // The actual calendar date with the start time, so a
        // logical day and a start time before the day boundary
        // never combine into a misleading date. A dateless
        // task (only in the 「また今度」 section; future
        // rows always have a date) says 「日付なし」
        // instead of its anchor day, and a dated one
        // keeps its original scheduled day, which
        // 「また今度」 never moves.
        let calendarDay = card.occurrence.actualCalendarDay
            ?? DayBoundary.current.calendarDay(
                logicalDay: card.occurrence.effectiveDay,
                hasStartTime: card.effective.hasStartTime,
                hour: card.effective.hour, minute: card.effective.minute)
        var parts = [card.effective.hasScheduledDate
            ? calendarDay.formatted(
                .dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits))
            : "日付なし"]
        if card.effective.hasStartTime {
            parts.append(card.effective.timeText)
        }
        parts += card.effective.tags.map { "#\($0)" }
        return parts.joined(separator: "・")
    }

    @ViewBuilder
    private func futureCardMenu(
        _ card: TaskCardData, isSkippedToday: Bool
    ) -> some View {
        if isSkippedToday, let onUndoSkip {
            Button {
                onUndoSkip(card)
            } label: {
                Label(SkipActionWording.undoTitle,
                      systemImage: SkipActionWording
                        .symbolName(isSkipped: true))
            }
        }
        Button {
            openOccurrence(
                card, items: futureNavigationItems)
        } label: {
            Label("編集", systemImage: "pencil")
        }
        if let shortcutName = card.effective.shortcutName {
            Button {
                TaskShortcutLauncher.run(shortcutName)
            } label: {
                Label("ショートカットを実行", systemImage: "bolt.circle")
            }
        }
        taskCreateAndTemplateMenuButtons(
            showCreate: newTaskCreator != nil,
            showTemplate: onSaveTemplate != nil,
            repeatKind: card.definition.repeatKind,
            onCreateNewTask: { newTaskCard = card },
            onSaveTemplate: {
                templateSaveDefinition = card
                    .definitionWithEffectiveValues(
                        validTags: taskTags)
            })
        Button(role: .destructive) {
            onDeleteOccurrence?(card)
        } label: {
            Label(card.definition.repeatKind == .once
                      ? "このタスクを削除" : "この回を削除",
                  systemImage: "trash")
        }
    }

    @ViewBuilder
    private func definitionMenu(_ definition: TaskDefinition) -> some View {
        Button { editingDefinition = definition } label: {
            Label(kind == .repeating ? "繰り返し設定を編集" : "編集",
                  systemImage: "pencil")
        }
        if kind == .repeating, onCreateTaskOccurrence != nil {
            Button {
                creatingDefinition = definition
            } label: {
                Label("手動でタスクを作る", systemImage: "plus.circle")
            }
        }
        if kind == .repeating, let onSetRepeatEnabled {
            if definition.isEnabled {
                Button {
                    onSetRepeatEnabled(definition, false)
                } label: {
                    Label("繰り返しを終わりにする",
                          systemImage: "stop.circle")
                }
            } else {
                Button {
                    onSetRepeatEnabled(definition, true)
                } label: {
                    Label("繰り返しを再開する",
                          systemImage: "play.circle")
                }
            }
        }
        if let shortcutName = definition.shortcutName {
            Button {
                TaskShortcutLauncher.run(shortcutName)
            } label: {
                Label("ショートカットを実行", systemImage: "bolt.circle")
            }
        }
        taskCreateAndTemplateMenuButtons(
            showCreate: false,
            showTemplate: onSaveTemplate != nil,
            repeatKind: definition.repeatKind,
            onCreateNewTask: {},
            onSaveTemplate: {
                templateSaveDefinition = definition
            })
        if kind == .repeating {
            Button {
                if let link = TaskSendLink.linkText(
                    for: definition, tagOrder: taskTags) {
                    shareLinkText = link
                } else {
                    showingSendUnavailable = true
                }
            } label: {
                Label("繰り返しタスクを送る",
                      systemImage: "paperplane")
            }
        }
        Button(role: .destructive) {
            onDeleteDefinition(definition)
        } label: {
            Label("繰り返し設定を削除", systemImage: "trash")
        }
    }
}
