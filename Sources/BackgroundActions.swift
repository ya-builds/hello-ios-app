import Foundation
import Network
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

// MARK: - Site check marks (shared by the screen and background checks)

/// A per-site "checking now" mark with its start time, stored in
/// UserDefaults so the foreground screen and a background Shortcut
/// action share it and never check the same site twice at once.
/// A mark older than 60 seconds is stale (its check was cut off)
/// and is ignored and cleaned up, so a site can never stay marked
/// forever.
enum SiteCheckMarkStore {
    private static let key = "pocketLink.siteCheckMarks.v1"
    private static let lock = NSLock()
    static let staleInterval: TimeInterval = 60

    private static func loadLocked() -> [String: Double] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func saveLocked(_ marks: [String: Double]) {
        if let data = try? JSONEncoder().encode(marks) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Claims the site for checking. Returns false when a fresh mark
    /// already exists (someone else is checking it now).
    @discardableResult
    static func claim(_ id: UUID, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var marks = loadLocked()
        let cutoff = now.timeIntervalSince1970 - staleInterval
        marks = marks.filter { $0.value > cutoff }
        if marks[id.uuidString] != nil {
            saveLocked(marks)
            return false
        }
        marks[id.uuidString] = now.timeIntervalSince1970
        saveLocked(marks)
        return true
    }

    static func release(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var marks = loadLocked()
        marks[id.uuidString] = nil
        saveLocked(marks)
    }

    /// Drops stale marks. Called when the app opens.
    static func pruneStale(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = now.timeIntervalSince1970 - staleInterval
        let marks = loadLocked().filter { $0.value > cutoff }
        saveLocked(marks)
    }
}

// MARK: - Background site check (サイトを全更新する（裏）)

enum BackgroundSiteCheckOrder: String {
    case oldestChecked
    case newestChecked
    case registered
}

/// Checks sites without opening the app. A background App Intent is
/// cut off after roughly 30 seconds, so this checks in parallel,
/// saves each result as it lands, and stops starting new checks
/// before the limit; calling it again continues with the sites
/// that are still old enough to be targets.
enum BackgroundSiteChecker {
    /// When the last background check of a site failed, so a dead
    /// site does not stay at the front of the queue forever. Only
    /// used for target/ordering decisions, never shown.
    private static let failureKey = "pocketLink.backgroundCheckFailures.v1"
    private static let failureLock = NSLock()
    /// Internal per-site cap so one unresponsive site cannot stall
    /// the whole run. Not a user setting.
    private static let perSiteTimeout: TimeInterval = 12
    private static let overallBudget: TimeInterval = 24
    private static let maxConcurrent = 4

    static func run(tag: String?, minAgeHours: Int,
                    order: BackgroundSiteCheckOrder) async {
        SiteCheckMarkStore.pruneStale()
        let now = Date()
        let defaults = UserDefaults.standard
        let globalTiming = CheckTiming(
            rawValue: defaults.string(forKey: "pocketLink.checkTiming") ?? ""
        ) ?? .always
        let items = loadItems()
        let failures = loadFailures()
        let minAge = TimeInterval(max(0, minAgeHours)) * 3600

        func effectiveCheckedAt(_ item: LinkItem) -> Date {
            max(item.lastCheckedAt ?? .distantPast,
                failures[item.id.uuidString].map { Date(timeIntervalSince1970: $0) }
                    ?? .distantPast)
        }

        var targets = items.filter { item in
            guard item.isArchived != true, !item.isUpdateExcludedSite,
                  item.url != nil else { return false }
            if let tag, !tag.isEmpty, tag != "すべて" {
                if tag == "なし" {
                    guard item.tagNames.isEmpty else { return false }
                } else {
                    guard item.tagNames.contains(tag) else { return false }
                }
            }
            return now.timeIntervalSince(effectiveCheckedAt(item)) >= minAge
        }
        switch order {
        case .oldestChecked:
            targets.sort { effectiveCheckedAt($0) < effectiveCheckedAt($1) }
        case .newestChecked:
            targets.sort { effectiveCheckedAt($0) > effectiveCheckedAt($1) }
        case .registered:
            break
        }
        guard !targets.isEmpty else { return }

        // Wi-Fi-only sites are skipped silently when not on Wi-Fi;
        // no confirmation dialog can be shown while locked.
        let needsWiFiJudgement = targets.contains {
            ($0.checkTiming.flatMap(CheckTiming.init(rawValue:)) ?? globalTiming) == .wifiOnly
        }
        let isWiFi = needsWiFiJudgement ? await currentIsWiFi() : false
        if needsWiFiJudgement, !isWiFi {
            targets.removeAll {
                ($0.checkTiming.flatMap(CheckTiming.init(rawValue:)) ?? globalTiming) == .wifiOnly
            }
        }
        guard !targets.isEmpty else { return }

        let deadline = now.addingTimeInterval(overallBudget)
        var index = 0
        await withTaskGroup(of: Void.self) { group in
            func startNext() {
                guard index < targets.count, Date() < deadline else { return }
                let item = targets[index]
                index += 1
                group.addTask {
                    await checkOne(item, deadline: deadline)
                }
            }
            for _ in 0..<min(maxConcurrent, targets.count) { startNext() }
            while await group.next() != nil {
                startNext()
            }
        }
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
    }

    private static func checkOne(_ item: LinkItem, deadline: Date) async {
        guard SiteCheckMarkStore.claim(item.id) else { return }
        defer { SiteCheckMarkStore.release(item.id) }
        guard let url = item.url else { return }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 1 else { return }
        let cap = min(perSiteTimeout, remaining)

        let outcome: Bool? = await withTaskGroup(of: Bool?.self) { group in
            group.addTask {
                await performCheck(item: item, url: url)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(cap))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        // nil means the cap hit or the network failed; remember the
        // failure time so the next run moves on to other sites.
        if outcome == nil {
            recordFailure(item.id)
        }
    }

    /// Returns true when the site answered (broken or not), nil on
    /// a network failure. Only check-result fields are written, and
    /// the latest stored items are re-read right before saving so
    /// foreground state (opened / read progress) is never clobbered.
    private static func performCheck(item: LinkItem, url: URL) async -> Bool? {
        var request = URLRequest(url: url, timeoutInterval: perSiteTimeout)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        var statusCode: Int?
        if let (_, response) = try? await URLSession.shared.data(for: request),
           let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
            if http.statusCode == 405 || http.statusCode == 501 {
                var getRequest = URLRequest(url: url, timeoutInterval: perSiteTimeout)
                getRequest.httpMethod = "GET"
                getRequest.cachePolicy = .reloadIgnoringLocalCacheData
                if let (_, getResponse) = try? await URLSession.shared.data(for: getRequest),
                   let getHTTP = getResponse as? HTTPURLResponse {
                    statusCode = getHTTP.statusCode
                }
            }
        }
        guard let statusCode else { return nil }
        let broken = statusCode >= 400
            && statusCode != 401 && statusCode != 403 && statusCode != 405
        applyResult(itemID: item.id, checkedAt: Date(), broken: broken)
        clearFailure(item.id)
        // Novel next-episode state is part of the check result.
        let isNovel = await MainActor.run { NovelStore.shared.isNovel(item) }
        if isNovel {
            await NovelStore.shared.checkNextEpisode(item)
        }
        return true
    }

    private static func applyResult(itemID: UUID, checkedAt: Date, broken: Bool) {
        let key = "pocketLink.items.v1"
        guard let data = UserDefaults.standard.data(forKey: key),
              var items = try? JSONDecoder().decode([LinkItem].self, from: data),
              let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].lastCheckedAt = checkedAt
        items[index].isLinkBroken = broken
        if let encoded = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    private static func loadItems() -> [LinkItem] {
        guard let data = UserDefaults.standard.data(forKey: "pocketLink.items.v1"),
              let decoded = try? JSONDecoder().decode([LinkItem].self, from: data)
        else { return LinkStore.defaults }
        return decoded
    }

    private static func loadFailures() -> [String: Double] {
        failureLock.lock()
        defer { failureLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: failureKey),
              let decoded = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func recordFailure(_ id: UUID) {
        failureLock.lock()
        defer { failureLock.unlock() }
        var failures: [String: Double] = [:]
        if let data = UserDefaults.standard.data(forKey: failureKey),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            failures = decoded
        }
        failures[id.uuidString] = Date().timeIntervalSince1970
        if let data = try? JSONEncoder().encode(failures) {
            UserDefaults.standard.set(data, forKey: failureKey)
        }
    }

    private static func clearFailure(_ id: UUID) {
        failureLock.lock()
        defer { failureLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: failureKey),
              var failures = try? JSONDecoder().decode([String: Double].self, from: data),
              failures[id.uuidString] != nil else { return }
        failures[id.uuidString] = nil
        if let encoded = try? JSONEncoder().encode(failures) {
            UserDefaults.standard.set(encoded, forKey: failureKey)
        }
    }

    /// Same Wi-Fi judgement as the screen: the default path using
    /// Wi-Fi, or a Wi-Fi-constrained path being satisfied (so a VPN
    /// on Wi-Fi still counts, and mobile data + VPN does not).
    static func currentIsWiFi() async -> Bool {
        await withCheckedContinuation { continuation in
            let box = WiFiJudgementBox(continuation: continuation)
            let monitor = NWPathMonitor()
            let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
            box.monitors = [monitor, wifiMonitor]
            monitor.pathUpdateHandler = { path in
                box.update(defaultUsesWiFi: path.usesInterfaceType(.wifi), wifiSatisfied: nil)
            }
            wifiMonitor.pathUpdateHandler = { path in
                box.update(defaultUsesWiFi: nil, wifiSatisfied: path.status == .satisfied)
            }
            let queue = DispatchQueue(label: "pocketLink.backgroundWiFi")
            monitor.start(queue: queue)
            wifiMonitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.5) {
                box.finish()
            }
        }
    }
}

private final class WiFiJudgementBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var defaultUsesWiFi: Bool?
    private var wifiSatisfied: Bool?
    var monitors: [NWPathMonitor] = []

    init(continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func update(defaultUsesWiFi: Bool?, wifiSatisfied: Bool?) {
        lock.lock()
        if let defaultUsesWiFi { self.defaultUsesWiFi = defaultUsesWiFi }
        if let wifiSatisfied { self.wifiSatisfied = wifiSatisfied }
        let bothKnown = self.defaultUsesWiFi != nil && self.wifiSatisfied != nil
        lock.unlock()
        if bothKnown { finish() }
    }

    func finish() {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        let result = (defaultUsesWiFi ?? false) || (wifiSatisfied ?? false)
        let monitors = self.monitors
        lock.unlock()
        monitors.forEach { $0.cancel() }
        continuation.resume(returning: result)
    }
}

// MARK: - Shared badge-target derivation (no UI)

/// Badge target tags for a logical day, derived from UserDefaults
/// with the same rules ContentView uses (unified day selections,
/// then legacy weekday settings, then the standard target).
enum BackgroundBadgeTargets {
    static func selections(defaults: UserDefaults = .standard) -> [String: DaySelection] {
        if let raw = defaults.string(forKey: "pocketLink.badgeDaySelectionsByTag"),
           !raw.isEmpty,
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: DaySelection].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        var weekdaysByTag: [String: Set<Int>] = [:]
        if let raw = defaults.string(forKey: "pocketLink.badgeWeekdaysByTag"),
           !raw.isEmpty,
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: [Int]].self, from: data) {
            weekdaysByTag = Dictionary(uniqueKeysWithValues: decoded.map {
                ($0.key, Set($0.value.filter { (1...7).contains($0) }))
            })
        } else {
            var legacy: [String: String] = [:]
            if let raw = defaults.string(forKey: "pocketLink.badgeTargetsByWeekday"),
               let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
                legacy = decoded
            }
            let standard = defaults.string(forKey: "pocketLink.badgeTarget") ?? "すべて"
            for weekday in 1...7 {
                let value = legacy[String(weekday)] ?? standard
                if !value.isEmpty && value != "対象なし" {
                    weekdaysByTag[value, default: []].insert(weekday)
                }
            }
        }
        return weekdaysByTag.mapValues { DaySelection(legacyWeekdays: $0) }
    }

    static func tags(on logicalDay: Date, defaults: UserDefaults = .standard) -> Set<String> {
        let overrides = DayPeriodStore.load(defaults: defaults)
        return Set(selections(defaults: defaults).filter {
            $0.value.matches(logicalDay, overrides: overrides)
        }.keys)
    }

    static func tagDisplayOrder(categories: [String],
                                defaults: UserDefaults = .standard) -> [String] {
        let valid = Set(["すべて", "なし"] + categories)
        var order: [String] = []
        if let raw = defaults.string(forKey: "pocketLink.tagDisplayOrder"),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            for tag in decoded where valid.contains(tag) && !order.contains(tag) {
                order.append(tag)
            }
        }
        if !order.contains("すべて") { order.insert("すべて", at: 0) }
        for tag in categories where !order.contains(tag) {
            if let noneIndex = order.firstIndex(of: "なし") {
                order.insert(tag, at: noneIndex)
            } else {
                order.append(tag)
            }
        }
        if !order.contains("なし") { order.append("なし") }
        return order
    }
}

// MARK: - Home screen update (ホーム画面を更新する（裏）)

/// Refreshes the badge, widget snapshot, notifications and Live
/// Activities from stored data, without opening the app. This is
/// the background counterpart of ContentView.refreshNotifications
/// plus updateBadge, reading settings from UserDefaults.
@MainActor
enum BackgroundHomeUpdater {
    static func run() async {
        let linkStore = LinkStore()
        let taskStore = TaskStore()
        let notificationStore = RemainingNotificationStore()
        let reminderStore = ReminderStore()
        let defaults = UserDefaults.standard

        // Badge
        let badgeCountMode = defaults.string(forKey: "pocketLink.badgeCountMode") ?? "unopened"
        let todayTags = BackgroundBadgeTargets.tags(
            on: DayBoundary.logicalDate(for: Date()))
        func inScope(_ item: LinkItem) -> Bool {
            todayTags.contains("すべて")
                || (todayTags.contains("なし") && item.tagNames.isEmpty)
                || !todayTags.isDisjoint(with: Set(item.tagNames))
        }
        let siteCount = badgeCountMode == "none" ? 0 : linkStore.items.filter { item in
            item.isArchived != true && !item.isOptionalSite && inScope(item)
                && !item.isDoneToday && !item.isSkippedToday
                && (badgeCountMode == "incomplete"
                    || !(item.lastOpenedAt.map {
                        DayBoundary.isSameLogicalDay($0, Date())
                    } ?? false))
        }.count
        let taskCount = badgeCountMode == "none" ? 0 : taskStore.targetCards().filter {
            $0.isPending
                && (todayTags.contains("すべて") || todayTags.contains($0.definition.tag))
        }.count
        try? await UNUserNotificationCenter.current()
            .setBadgeCount(siteCount + taskCount)

        // Widget snapshot
        publishWidgetSnapshot(linkStore: linkStore, taskStore: taskStore)

        // Live Activities
        PomodoroStore.saveNotificationEnabled(notificationStore.masterEnabled)
        PomodoroStore.schedulePhaseEndNotification(
            for: PomodoroStore.loadEffectiveState())
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        await StartedEntryLiveActivityActionHandler.syncCurrentStoredAndWait()

        // Notifications
        let context = RemainingNotificationContext(
            items: linkStore.items,
            badgeDaySelectionsByTag: BackgroundBadgeTargets.selections(),
            dayPeriodOverrides: DayPeriodStore.load(),
            taskCards: taskStore.visibleCards(),
            taskDefinitions: taskStore.definitions,
            taskOccurrences: taskStore.occurrences,
            taskTags: Set(linkStore.categories.filter { taskStore.isTaskTag($0) }),
            tagOrder: BackgroundBadgeTargets.tagDisplayOrder(
                categories: linkStore.categories),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes
        )
        reminderStore.notificationsEnabled = notificationStore.masterEnabled
        let remainingBudget = max(0, 64 - reminderStore.estimatedPendingCount)
        let scheduledRemaining = await notificationStore.schedule(
            context: context, budget: remainingBudget)
        reminderStore.pendingLimit = max(0, 64 - scheduledRemaining)
        reminderStore.notificationsEnabled = notificationStore.masterEnabled
        await reminderStore.scheduleAll(requestPermission: false)
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
    }

    private static func publishWidgetSnapshot(linkStore: LinkStore,
                                              taskStore: TaskStore) {
        let defaults = UserDefaults.standard
        func string(_ key: String, _ fallback: String) -> String {
            defaults.string(forKey: key) ?? fallback
        }
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        func photoSettings(_ key: String) -> SurfacePhotoSettings {
            guard let raw = defaults.string(forKey: key),
                  let data = raw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(
                    SurfacePhotoSettings.self, from: data)
            else { return SurfacePhotoSettings() }
            return decoded.normalized
        }
        let widgetPhoto = photoSettings("pocketLink.widgetPhotoSettings")
        let liveActivityPhoto = photoSettings("pocketLink.liveActivityPhotoSettings")
        SurfacePhotoLocalStore.syncToAppGroup(
            widget: widgetPhoto, liveActivity: liveActivityPhoto)

        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let calendar = Calendar.current
        let sortMode = string("pocketLink.sortMode", "manual")
        func sortedSites(_ pool: [LinkItem]) -> [LinkItem] {
            switch sortMode {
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
                let order = Dictionary(uniqueKeysWithValues:
                    linkStore.sortedItems.enumerated().map { ($1.id, $0) })
                return pool.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
            }
        }

        var days: [PhoneWidgetDay] = []
        for offset in 0...7 {
            guard let logicalDay = calendar.date(
                byAdding: .day, value: offset, to: logicalToday) else { continue }
            let badgeTags = BackgroundBadgeTargets.tags(on: logicalDay)
            func inScope(_ item: LinkItem) -> Bool {
                badgeTags.contains("すべて")
                    || (badgeTags.contains("なし") && item.tagNames.isEmpty)
                    || !badgeTags.isDisjoint(with: Set(item.tagNames))
            }
            var entries: [PhoneWidgetEntry] = []
            if offset == 0 {
                for card in taskStore.visibleCards().filter(\.isPending) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.definition.text, memo: card.displayMemo,
                        tags: [card.definition.tag], isOptional: false,
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(card.definition.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.definition.estimateMinutes,
                        startTimeText: card.definition.hasStartTimeValue
                            ? card.definition.timeText : nil))
                }
            } else {
                for card in taskStore.visibleCards().filter({ card in
                    guard card.isPending else { return false }
                    if card.definition.autoExpires,
                       let deadline = card.definition.deadlineDate(
                           effectiveDay: card.occurrence.effectiveDay,
                           boundary: boundary),
                       deadline <= boundary.actualStart(ofLogicalDay: logicalDay) {
                        return false
                    }
                    return true
                }) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.definition.text, memo: card.displayMemo,
                        tags: [card.definition.tag], isOptional: false,
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(card.definition.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.definition.estimateMinutes,
                        startTimeText: card.definition.hasStartTimeValue
                            ? card.definition.timeText : nil))
                }
                for occurrence in taskStore.occurrences
                where occurrence.status == .pending
                    && occurrence.effectiveDay == logicalDay
                    && !entries.contains(where: {
                        $0.id == "task-\(occurrence.id.uuidString)"
                    }) {
                    guard let definition = taskStore.definitions.first(
                        where: { $0.id == occurrence.definitionID }) else { continue }
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(occurrence.id.uuidString)", kind: "task",
                        title: definition.text, memo: definition.memo,
                        tags: [definition.tag], isOptional: false,
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(definition.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: occurrence.startedAt,
                        estimateMinutes: definition.estimateMinutes,
                        startTimeText: definition.hasStartTimeValue
                            ? definition.timeText : nil))
                }
                for definition in taskStore.definitions where definition.isEnabled
                    && TaskStore.isScheduled(definition, on: logicalDay) {
                    let existing = taskStore.occurrences.first {
                        $0.definitionID == definition.id
                            && calendar.startOfDay(for: $0.scheduledDay) == logicalDay
                    }
                    if let existing {
                        guard existing.status == .pending else { continue }
                        entries.append(PhoneWidgetEntry(
                            id: "task-\(existing.id.uuidString)", kind: "task",
                            title: definition.text, memo: definition.memo,
                            tags: [definition.tag], isOptional: false,
                            isTodayTarget: badgeTags.contains("すべて")
                                || badgeTags.contains(definition.tag),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            startedAt: existing.startedAt,
                            estimateMinutes: definition.estimateMinutes,
                            startTimeText: definition.hasStartTimeValue
                                ? definition.timeText : nil))
                    } else if (definition.skippedScheduledDays ?? []).contains(where: {
                                  Calendar.current.startOfDay(for: $0) == logicalDay
                              }) {
                        continue
                    } else if definition.skipsNextIfPendingExists,
                              taskStore.hasPendingOccurrence(
                                forRepeatOriginID: definition.id) {
                        continue
                    } else {
                        entries.append(PhoneWidgetEntry(
                            id: "task-future-\(definition.id.uuidString)-\(Int(logicalDay.timeIntervalSince1970))",
                            kind: "task",
                            title: definition.text, memo: definition.memo,
                            tags: [definition.tag], isOptional: false,
                            isTodayTarget: badgeTags.contains("すべて")
                                || badgeTags.contains(definition.tag),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            estimateMinutes: definition.estimateMinutes,
                            startTimeText: definition.hasStartTimeValue
                                ? definition.timeText : nil))
                    }
                }
            }
            let sitePool = linkStore.items.filter { item in
                item.isArchived != true
                    && (offset > 0 || (!item.isDoneToday && !item.isSkippedToday))
            }
            for item in sortedSites(sitePool) {
                entries.append(PhoneWidgetEntry(
                    id: "site-\(item.id.uuidString)", kind: "site",
                    title: item.title, memo: item.memo ?? "",
                    tags: item.tagNames, isOptional: item.isOptionalSite,
                    isTodayTarget: !item.isOptionalSite && inScope(item),
                    isOptionalTodayScope: item.isOptionalSite && inScope(item),
                    sortIndex: entries.count,
                    startedAt: offset == 0 && item.isStartedToday ? item.startedAt : nil,
                    estimateMinutes: item.estimateMinutes,
                    startTimeText: item.startTimeText))
            }
            days.append(PhoneWidgetDay(
                logicalDay: logicalDay,
                validFrom: boundary.actualStart(ofLogicalDay: logicalDay),
                entries: entries))
        }

        let rewardPoints = RewardPointsStore()
        let healthSteps = HealthStepsStore()
        let dayRecords: [String: DayRecord] = {
            guard let data = defaults.data(forKey: "pocketLink.dayRecords.v1"),
                  let decoded = try? JSONDecoder().decode(
                    [String: DayRecord].self, from: data)
            else { return [:] }
            return decoded
        }()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let todayKey = formatter.string(from: calendar.startOfDay(for: logicalToday))
        let todayRecord = dayRecords[todayKey]

        let snapshot = PhoneWidgetSnapshot(
            generatedAt: Date(),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
            tags: linkStore.categories.map {
                PhoneWidgetTag(name: $0, colorRaw: linkStore.tagColors[$0] ?? "",
                               kind: taskStore.isTaskTag($0) ? "task" : "normal")
            },
            days: days,
            defaults: PhoneWidgetDefaults(
                tag: string("pocketLink.widgetTag", "すべて"),
                scope: string("pocketLink.widgetScope", "all"),
                includeOptional: bool("pocketLink.widgetIncludeOptional", true),
                background: string("pocketLink.widgetBackground", "seasonal"),
                showCharacter: bool("pocketLink.widgetShowCharacter", true),
                showRowBackground: bool("pocketLink.widgetShowRowBackground", true),
                homeActionMode: string("pocketLink.widgetHomeActionMode", "immediate"),
                lockActionMode: string("pocketLink.widgetLockActionMode", "displayOnly"),
                widgetPhoto: widgetPhoto,
                liveActivityPhoto: liveActivityPhoto),
            themeID: rewardPoints.resolvedThemeID(),
            themeMode: rewardPoints.themeMode,
            selectedThemeID: rewardPoints.selectedThemeID,
            initialFreeThemeID: rewardPoints.initialFreeThemeID,
            unlockedThemeIDs: rewardPoints.unlockedIDs
                .filter { $0.hasPrefix("theme:") }.sorted(),
            specialBackgroundID: rewardPoints.specialBackgroundID,
            characterID: string("pocketLink.character", "bear"),
            accessoryID: string("pocketLink.bearAccessory", "season"),
            themeColorRaw: string("pocketLink.themeColor", "teal"),
            pointsBalance: rewardPoints.balance,
            characterDisplayModeRaw: string("pocketLink.characterDisplayMode", "large"),
            healthSteps: healthSteps.displaySnapshot(boundary: boundary),
            dailyNote: DailyNoteDisplaySnapshot(
                logicalDay: logicalToday,
                memo: todayRecord?.memo ?? "",
                photoFileName: todayRecord?.dailyPhotoFileName),
            appLockDisplayRaw: AppLockStore.currentConfig()
                .effectiveWidgetDisplay.rawValue
        )
        PhoneWidgetSync.publish(snapshot)
    }
}

// MARK: - Backup settings and writer (バックアップする（裏）)

/// Folder / generations / weekday settings for the background
/// backup. Unset folder means not configured: the Shortcut action
/// then does nothing. Only files this app created (the fixed name
/// pattern) are counted or pruned; other files in the folder are
/// never touched.
@MainActor
final class BackupSettingsStore: ObservableObject {
    static let shared = BackupSettingsStore()

    @Published private(set) var folderName: String?
    @Published var generations: Int {
        didSet {
            UserDefaults.standard.set(
                min(max(generations, 1), 100),
                forKey: "pocketLink.autoBackup.generations")
        }
    }
    /// Calendar weekdays (1 = Sunday ... 7 = Saturday) on which the
    /// Shortcut action runs. Empty means it never runs from the
    /// Shortcut. The manual button ignores this.
    @Published var weekdays: Set<Int> {
        didSet {
            let cleaned = Set(weekdays.filter { (1...7).contains($0) })
            if cleaned != weekdays {
                // Assigning inside didSet does not re-trigger it.
                weekdays = cleaned
            }
            UserDefaults.standard.set(
                cleaned.sorted(),
                forKey: "pocketLink.autoBackup.weekdays")
            // Keep the old single-weekday key in step so an older
            // build still runs on one of the chosen days.
            if let first = cleaned.sorted().first {
                UserDefaults.standard.set(
                    first, forKey: "pocketLink.autoBackup.weekday")
            }
        }
    }

    func toggleWeekday(_ weekday: Int) {
        if weekdays.contains(weekday) {
            weekdays.remove(weekday)
        } else {
            weekdays.insert(weekday)
        }
    }
    @Published private(set) var isRunning = false
    @Published private(set) var lastSuccessAt: Date?
    @Published private(set) var lastError: String?
    /// iCloud sync-copy destination (separate from the backup
    /// folder). Unset means sync copy does not run.
    @Published private(set) var syncFolderName: String?
    /// Sync-copy generations. 0 means "same as the main backup".
    @Published var syncGenerations: Int {
        didSet {
            UserDefaults.standard.set(
                min(max(syncGenerations, 0), 100),
                forKey: "pocketLink.autoBackup.syncGenerations")
        }
    }
    @Published var syncWifiOnly: Bool {
        didSet {
            UserDefaults.standard.set(
                syncWifiOnly, forKey: "pocketLink.autoBackup.syncWifiOnly")
        }
    }
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var lastSyncError: String?

    private init() {
        let defaults = UserDefaults.standard
        folderName = defaults.string(forKey: "pocketLink.autoBackup.folderName")
        let storedGenerations = defaults.integer(
            forKey: "pocketLink.autoBackup.generations")
        generations = storedGenerations > 0 ? min(storedGenerations, 100) : 7
        if let stored = defaults.array(forKey: "pocketLink.autoBackup.weekdays")
            as? [Int] {
            weekdays = Set(stored.filter { (1...7).contains($0) })
        } else {
            // Carry over the old single-weekday setting.
            let storedWeekday = defaults.integer(
                forKey: "pocketLink.autoBackup.weekday")
            weekdays = [(1...7).contains(storedWeekday) ? storedWeekday : 1]
        }
        let lastSuccess = defaults.double(forKey: "pocketLink.autoBackup.lastSuccessAt")
        lastSuccessAt = lastSuccess > 0 ? Date(timeIntervalSince1970: lastSuccess) : nil
        lastError = defaults.string(forKey: "pocketLink.autoBackup.lastError")
        syncFolderName = defaults.string(
            forKey: "pocketLink.autoBackup.syncFolderName")
        syncGenerations = min(max(defaults.integer(
            forKey: "pocketLink.autoBackup.syncGenerations"), 0), 100)
        syncWifiOnly = defaults.object(
            forKey: "pocketLink.autoBackup.syncWifiOnly") == nil
            ? true
            : defaults.bool(forKey: "pocketLink.autoBackup.syncWifiOnly")
        let lastSync = defaults.double(forKey: "pocketLink.autoBackup.lastSyncAt")
        lastSyncAt = lastSync > 0 ? Date(timeIntervalSince1970: lastSync) : nil
        lastSyncError = defaults.string(forKey: "pocketLink.autoBackup.lastSyncError")
    }

    var isSyncConfigured: Bool {
        UserDefaults.standard.data(
            forKey: "pocketLink.autoBackup.syncFolderBookmark") != nil
    }

    var effectiveSyncGenerations: Int {
        syncGenerations > 0 ? syncGenerations : generations
    }

    var isConfigured: Bool {
        UserDefaults.standard.data(forKey: "pocketLink.autoBackup.folderBookmark") != nil
    }

    /// Settings reset: folder, generations and weekdays return to
    /// their initial values. The last-success record stays.
    func resetSettings() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "pocketLink.autoBackup.folderBookmark")
        defaults.removeObject(forKey: "pocketLink.autoBackup.folderName")
        folderName = nil
        generations = 7
        weekdays = [1]
        lastError = nil
        defaults.removeObject(forKey: "pocketLink.autoBackup.lastError")
        defaults.removeObject(forKey: "pocketLink.autoBackup.syncFolderBookmark")
        defaults.removeObject(forKey: "pocketLink.autoBackup.syncFolderName")
        syncFolderName = nil
        syncGenerations = 0
        syncWifiOnly = true
        lastSyncError = nil
        defaults.removeObject(forKey: "pocketLink.autoBackup.lastSyncError")
    }

    /// Applies sync-copy settings restored from a backup. A nil
    /// value (older backup) returns them to the initial values.
    func importSyncSettings(_ settings: BackupSyncSettings?) {
        let defaults = UserDefaults.standard
        if let bookmark = settings?.folderBookmark {
            defaults.set(bookmark, forKey: "pocketLink.autoBackup.syncFolderBookmark")
        } else {
            defaults.removeObject(forKey: "pocketLink.autoBackup.syncFolderBookmark")
        }
        syncFolderName = settings?.folderName
        if let name = settings?.folderName {
            defaults.set(name, forKey: "pocketLink.autoBackup.syncFolderName")
        } else {
            defaults.removeObject(forKey: "pocketLink.autoBackup.syncFolderName")
        }
        syncGenerations = settings?.generations ?? 0
        syncWifiOnly = settings?.wifiOnly ?? true
    }

    func setSyncFolder(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            UserDefaults.standard.set(
                bookmark, forKey: "pocketLink.autoBackup.syncFolderBookmark")
            UserDefaults.standard.set(
                url.lastPathComponent, forKey: "pocketLink.autoBackup.syncFolderName")
            syncFolderName = url.lastPathComponent
            lastSyncError = nil
            UserDefaults.standard.removeObject(
                forKey: "pocketLink.autoBackup.lastSyncError")
        } catch {
            recordSyncError("同期コピー先フォルダを記録できませんでした。")
        }
    }

    func setFolder(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            UserDefaults.standard.set(
                bookmark, forKey: "pocketLink.autoBackup.folderBookmark")
            UserDefaults.standard.set(
                url.lastPathComponent, forKey: "pocketLink.autoBackup.folderName")
            folderName = url.lastPathComponent
            lastError = nil
            UserDefaults.standard.removeObject(forKey: "pocketLink.autoBackup.lastError")
        } catch {
            recordError("保存先フォルダを記録できませんでした。")
        }
    }

    /// Runs the backup. With `respectWeekday` (the Shortcut action)
    /// it silently does nothing on other weekdays or when no folder
    /// is configured. The manual button passes false.
    func run(respectWeekday: Bool) async {
        guard !isRunning else { return }
        if respectWeekday {
            guard isConfigured else { return }
            let today = Calendar.current.component(.weekday, from: Date())
            guard weekdays.contains(today) else { return }
        }
        guard isConfigured else {
            recordError("保存先フォルダが未設定です。")
            return
        }
        isRunning = true
        defer { isRunning = false }
        do {
            let data = try CombinedBackupBuilder.makeCombinedBackupData()
            try writeAndPrune(data: data)
            lastSuccessAt = Date()
            lastError = nil
            UserDefaults.standard.set(
                lastSuccessAt!.timeIntervalSince1970,
                forKey: "pocketLink.autoBackup.lastSuccessAt")
            UserDefaults.standard.removeObject(forKey: "pocketLink.autoBackup.lastError")
        } catch {
            recordError(error.localizedDescription)
            return
        }
        // Sync copy runs only after the main backup succeeded.
        // Its failure never turns the backup itself into a failure.
        await runSyncCopyIfNeeded()
    }

    private func runSyncCopyIfNeeded() async {
        guard isSyncConfigured else { return }
        if syncWifiOnly, await !BackgroundSiteChecker.currentIsWiFi() {
            // Skipped this time; the next backup on Wi-Fi catches up.
            return
        }
        do {
            try syncCopy()
            lastSyncAt = Date()
            lastSyncError = nil
            UserDefaults.standard.set(
                lastSyncAt!.timeIntervalSince1970,
                forKey: "pocketLink.autoBackup.lastSyncAt")
            UserDefaults.standard.removeObject(
                forKey: "pocketLink.autoBackup.lastSyncError")
        } catch {
            recordSyncError(error.localizedDescription)
        }
    }

    private func recordSyncError(_ message: String) {
        lastSyncError = message
        UserDefaults.standard.set(
            message, forKey: "pocketLink.autoBackup.lastSyncError")
    }

    private func resolveFolder(bookmarkKey: String) throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw BackupError.folderNotConfigured
        }
        var isStale = false
        let folder = try URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        if isStale,
           let refreshed = try? folder.bookmarkData(
               options: .minimalBookmark,
               includingResourceValuesForKeys: nil,
               relativeTo: nil) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
        }
        return folder
    }

    /// Mirrors this app's backup files from the backup folder to
    /// the sync-copy folder, keeping the chosen number of
    /// generations. Only files matching the fixed name pattern
    /// are copied or deleted; anything else in either folder is
    /// left alone.
    private func syncCopy() throws {
        let source = try resolveFolder(
            bookmarkKey: "pocketLink.autoBackup.folderBookmark")
        let destination = try resolveFolder(
            bookmarkKey: "pocketLink.autoBackup.syncFolderBookmark")
        let sourceAccess = source.startAccessingSecurityScopedResource()
        defer { if sourceAccess { source.stopAccessingSecurityScopedResource() } }
        let destinationAccess = destination.startAccessingSecurityScopedResource()
        defer {
            if destinationAccess {
                destination.stopAccessingSecurityScopedResource()
            }
        }
        let fileManager = FileManager.default
        let sourceNames = try fileManager.contentsOfDirectory(atPath: source.path)
        let desired = Array(sourceNames.filter(Self.isBackupFileName)
            .sorted(by: >).prefix(max(1, effectiveSyncGenerations)))
        let desiredSet = Set(desired)
        for name in desired {
            let from = source.appendingPathComponent(name)
            let to = destination.appendingPathComponent(name)
            let sourceSize = (try? fileManager.attributesOfItem(
                atPath: from.path))?[.size] as? NSNumber
            let destinationSize = (try? fileManager.attributesOfItem(
                atPath: to.path))?[.size] as? NSNumber
            if let sourceSize, let destinationSize,
               sourceSize == destinationSize {
                continue
            }
            let temporary = destination.appendingPathComponent(
                ".mainichi-chotto-backup-\(UUID().uuidString).tmp")
            do {
                try fileManager.copyItem(at: from, to: temporary)
                if fileManager.fileExists(atPath: to.path) {
                    try fileManager.removeItem(at: to)
                }
                try fileManager.moveItem(at: temporary, to: to)
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
        }
        let destinationNames = (try? fileManager.contentsOfDirectory(
            atPath: destination.path)) ?? []
        for name in destinationNames.filter(Self.isBackupFileName)
        where !desiredSet.contains(name) {
            try? fileManager.removeItem(
                at: destination.appendingPathComponent(name))
        }
    }

    private func recordError(_ message: String) {
        lastError = message
        UserDefaults.standard.set(message, forKey: "pocketLink.autoBackup.lastError")
    }

    static let fileNamePrefix = "mainichi-chotto-backup-"

    static func isBackupFileName(_ name: String) -> Bool {
        // mainichi-chotto-backup-yyyyMMdd-HHmmss.json
        guard name.hasPrefix(fileNamePrefix), name.hasSuffix(".json") else {
            return false
        }
        let middle = name.dropFirst(fileNamePrefix.count).dropLast(5)
        let parts = middle.split(separator: "-")
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 6 else {
            return false
        }
        return parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    private func writeAndPrune(data: Data) throws {
        guard let bookmark = UserDefaults.standard.data(
            forKey: "pocketLink.autoBackup.folderBookmark") else {
            throw BackupError.folderNotConfigured
        }
        var isStale = false
        let folder = try URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        if isStale {
            // Refresh the bookmark while we still can reach it.
            if let refreshed = try? folder.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil) {
                UserDefaults.standard.set(
                    refreshed, forKey: "pocketLink.autoBackup.folderBookmark")
            }
        }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let fileName = Self.fileNamePrefix + formatter.string(from: Date()) + ".json"
        let destination = folder.appendingPathComponent(fileName)
        // Write to a temporary name first, then rename, so a killed
        // app never leaves a half-written backup under the real name.
        let temporary = folder.appendingPathComponent(
            ".mainichi-chotto-backup-\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }

        // Prune only after the new file exists, and only files this
        // app created. Changing the generations setting alone never
        // deletes anything; pruning happens here, on the next backup.
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: folder.path)) ?? []
        let backups = names.filter(Self.isBackupFileName).sorted(by: >)
        for name in backups.dropFirst(max(1, generations)) {
            try? FileManager.default.removeItem(
                at: folder.appendingPathComponent(name))
        }
    }

    enum BackupError: LocalizedError {
        case folderNotConfigured
        var errorDescription: String? {
            "保存先フォルダが未設定です。"
        }
    }
}

/// The one combined-backup builder. The manual 全部 export, the
/// settings-only export and the automatic backup all go through
/// here, so they can never drift apart; eventually only the
/// backup remains. It reads stored data, so it also works without
/// the UI (locked, from a Shortcut automation). The screen passes
/// its live stores so in-memory state is what gets written; the
/// background passes nothing and fresh stores read the same
/// stored data.
@MainActor
enum CombinedBackupBuilder {
    static func makeCombinedBackupData(
        linkStore: LinkStore? = nil,
        taskStore: TaskStore? = nil,
        reminderStore: ReminderStore? = nil,
        notificationStore: RemainingNotificationStore? = nil,
        rewardPoints: RewardPointsStore? = nil,
        healthSteps: HealthStepsStore? = nil,
        weatherTasks: WeatherTaskStore? = nil
    ) throws -> Data {
        let combined = makeCombinedBackup(
            linkStore: linkStore, taskStore: taskStore,
            reminderStore: reminderStore,
            notificationStore: notificationStore,
            rewardPoints: rewardPoints, healthSteps: healthSteps,
            weatherTasks: weatherTasks)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(combined)
    }

    static func makeCombinedBackup(
        linkStore: LinkStore? = nil,
        taskStore: TaskStore? = nil,
        reminderStore: ReminderStore? = nil,
        notificationStore: RemainingNotificationStore? = nil,
        rewardPoints: RewardPointsStore? = nil,
        healthSteps: HealthStepsStore? = nil,
        weatherTasks: WeatherTaskStore? = nil
    ) -> CombinedBackup {
        let defaults = UserDefaults.standard
        func string(_ key: String, _ fallback: String) -> String {
            defaults.string(forKey: key) ?? fallback
        }
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        func double(_ key: String, _ fallback: Double) -> Double {
            defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
        }
        func photoSettings(_ key: String) -> SurfacePhotoSettings {
            guard let raw = defaults.string(forKey: key),
                  let data = raw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(
                    SurfacePhotoSettings.self, from: data)
            else { return SurfacePhotoSettings() }
            return decoded.normalized
        }
        func decodeDict<T: Decodable>(_ key: String) -> [String: T]? {
            guard let raw = defaults.string(forKey: key), !raw.isEmpty,
                  let data = raw.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode([String: T].self, from: data)
        }

        let linkStore = linkStore ?? LinkStore()
        let taskStore = taskStore ?? TaskStore()
        let reminderStore = reminderStore ?? ReminderStore()
        let notificationStore = notificationStore
            ?? RemainingNotificationStore()
        let rewardPoints = rewardPoints ?? RewardPointsStore()
        let healthSteps = healthSteps ?? HealthStepsStore()
        let weatherTasks = weatherTasks ?? WeatherTaskStore()
        let novelStore = NovelStore.shared
        let notificationSettings = notificationStore.settings
        let dayPeriods = DayPeriodStore.load()

        // Unified list font size, derived from the legacy pair
        // when the migration has not run yet (e.g. a background
        // backup before the app was opened after updating).
        let storedListFontSize = string("pocketLink.listFontSize", "")
        let backupListFontSize: String
        if ["standard", "large", "system"].contains(storedListFontSize) {
            backupListFontSize = storedListFontSize
        } else if string("pocketLink.fontSizeMode", "app") == "system" {
            backupListFontSize = "system"
        } else if string("pocketLink.fontStyle", "standard") == "large" {
            backupListFontSize = "large"
        } else {
            backupListFontSize = "standard"
        }
        let backupFontStyle = string("pocketLink.fontStyle", "standard") == "large"
            ? "standard" : string("pocketLink.fontStyle", "standard")
        let settings = SettingsBackup(
            displayMode: string("pocketLink.displayMode", DisplayMode.list.rawValue),
            initialCategory: string("pocketLink.initialCategory", "すべて"),
            globalCheckTiming: string(
                "pocketLink.checkTiming", CheckTiming.always.rawValue),
            sortMode: string("pocketLink.sortMode", "manual"),
            startupMode: string("pocketLink.startupMode", "restore"),
            reminders: reminderStore.items,
            signingEnabled: reminderStore.signingEnabled,
            signingHour: reminderStore.signingHour,
            signingMinute: reminderStore.signingMinute,
            shortcutName: reminderStore.shortcutName,
            categories: linkStore.categories,
            globalPageZoom: double("pocketLink.globalPageZoom", 1.0),
            badgeTarget: string("pocketLink.badgeTarget", "すべて"),
            badgeTargetsByWeekday: decodeDict("pocketLink.badgeTargetsByWeekday") ?? [:],
            swipeSwapped: bool("pocketLink.swipeSwapped", false),
            badgeWeekdaysByTag: decodeDict("pocketLink.badgeWeekdaysByTag"),
            badgeDaySelectionsByTag: decodeDict("pocketLink.badgeDaySelectionsByTag"),
            dayPeriodOverrides: dayPeriods.isEmpty ? nil : dayPeriods,
            badgeCountMode: string("pocketLink.badgeCountMode", "unopened"),
            tagDisplayOrder: BackgroundBadgeTargets.tagDisplayOrder(
                categories: linkStore.categories),
            tagColors: linkStore.tagColors,
            hiddenFromTagBarTags: Array(linkStore.hiddenFromTagBarTags).sorted(),
            novelSettings: novelStore.settings,
            novelProgress: novelStore.progressByItem,
            novelEpisodeLists: novelStore.episodeListsByItem,
            appearance: AppearanceBackup(
                bearName: string("pocketLink.bearName", "くま"),
                themeColor: string("pocketLink.themeColor", "teal"),
                bearAccessory: string("pocketLink.bearAccessory", "season"),
                bearScarfColor: string("pocketLink.bearScarfColor", "theme"),
                fontStyle: backupFontStyle,
                fontSizeMode: backupListFontSize == "system" ? "system" : "app",
                listFontSize: backupListFontSize,
                character: string("pocketLink.character", "bear"),
                characterNames: string("pocketLink.characterNames", "{}"),
                characterDisplayMode: string(
                    "pocketLink.characterDisplayMode", "large"),
                roomBackgroundMode: string("pocketLink.roomBackgroundMode", "strong"),
                appearanceMode: string("pocketLink.appearanceMode", "system"),
                showPhrase: bool("pocketLink.showPhrase", true),
                showDoneProgress: bool("pocketLink.showDoneProgress", true),
                showProgressBar: bool("pocketLink.showProgressBar", true),
                showTodayDecorations: bool("pocketLink.showTodayDecorations", true),
                showDonePraise: bool("pocketLink.showDonePraise", true),
                seenUnlockIDs: string("pocketLink.seenUnlockIDs", ""),
                unseenUnlockIDs: string("pocketLink.unseenUnlockIDs", ""),
                customBackgroundEnabled: bool(
                    "pocketLink.customBackgroundEnabled", false),
                customBackgroundMode: string("pocketLink.customBackgroundMode", "fill"),
                customBackgroundScale: double("pocketLink.customBackgroundScale", 1.0),
                customBackgroundOffsetX: double(
                    "pocketLink.customBackgroundOffsetX", 0.0),
                customBackgroundOffsetY: double(
                    "pocketLink.customBackgroundOffsetY", 0.0),
                customBackgroundData: CustomBackgroundStore.loadData(),
                alternateIconName: UIApplication.shared.alternateIconName ?? "",
                points: rewardPoints.exportState(),
                widgetDefaults: PhoneWidgetDefaults(
                    tag: string("pocketLink.widgetTag", "すべて"),
                    scope: string("pocketLink.widgetScope", "all"),
                    includeOptional: bool("pocketLink.widgetIncludeOptional", true),
                    background: string("pocketLink.widgetBackground", "seasonal"),
                    showCharacter: bool("pocketLink.widgetShowCharacter", true),
                    showRowBackground: bool(
                        "pocketLink.widgetShowRowBackground", true),
                    homeActionMode: string(
                        "pocketLink.widgetHomeActionMode", "immediate"),
                    lockActionMode: string(
                        "pocketLink.widgetLockActionMode", "displayOnly"),
                    widgetPhoto: photoSettings("pocketLink.widgetPhotoSettings"),
                    liveActivityPhoto: photoSettings(
                        "pocketLink.liveActivityPhotoSettings")),
                widgetPhoto: photoSettings("pocketLink.widgetPhotoSettings"),
                widgetPhotoData: SurfacePhotoLocalStore.loadData(.widget),
                liveActivityPhoto: photoSettings(
                    "pocketLink.liveActivityPhotoSettings"),
                liveActivityPhotoData: SurfacePhotoLocalStore.loadData(.liveActivity)
            ),
            behavior: BehaviorBackup(
                siteSettingsSort: string("pocketLink.siteSettingsSort", "name"),
                watchScope: string("pocketLink.watchScope", "all"),
                watchIncludeOptional: bool("pocketLink.watchIncludeOptional", true),
                moveDoneToBottom: bool("pocketLink.moveDoneToBottom", true),
                hideDoneToday: bool("pocketLink.hideDoneToday", false),
                doneDisplayMode: string("pocketLink.doneDisplayMode", ""),
                wifiPrefetch: bool("pocketLink.wifiPrefetch", true),
                pomodoro: PomodoroStore.loadSettings(),
                health: healthSteps.exportState(),
                weather: weatherTasks.exportState()
            ),
            tasks: taskStore.exportBackup(),
            notifications: NotificationBackup(
                masterEnabled: notificationSettings.masterEnabled,
                snoozeMinutes: notificationSettings.snoozeMinutes,
                rules: notificationSettings.rules,
                signingManualExpiry: reminderStore.manualExpiry,
                backupEnabled: reminderStore.backupEnabled,
                backupDays: reminderStore.backupDays,
                backupHour: reminderStore.backupHour,
                backupMinute: reminderStore.backupMinute
            ),
            taskAddPermissions: TaskAddPermissionBackup(
                linkAllowed: bool("pocketLink.taskAdd.linkAllowed", false),
                linkConfirmation: bool("pocketLink.taskAdd.linkConfirmation", true),
                shortcutAllowed: bool("pocketLink.taskAdd.shortcutAllowed", false),
                shortcutConfirmation: bool(
                    "pocketLink.taskAdd.shortcutConfirmation", true)
            ),
            appLock: AppLockStore.currentConfig(),
            shareSiteConfirmation: bool(
                "pocketLink.shareSite.confirmation", false),
            backupSync: BackupSyncSettings(
                folderName: defaults.string(
                    forKey: "pocketLink.autoBackup.syncFolderName"),
                folderBookmark: defaults.data(
                    forKey: "pocketLink.autoBackup.syncFolderBookmark"),
                generations: defaults.integer(
                    forKey: "pocketLink.autoBackup.syncGenerations"),
                wifiOnly: bool("pocketLink.autoBackup.syncWifiOnly", true))
        )

        // Today's record and past expired counts are recomputed
        // exactly like the screen does, even when the app has not
        // been opened today, and written back so the stored
        // records and the backup agree.
        let storedDayRecords: [String: DayRecord] = {
            guard let data = defaults.data(forKey: "pocketLink.dayRecords.v1"),
                  let decoded = try? JSONDecoder().decode(
                    [String: DayRecord].self, from: data)
            else { return [:] }
            return decoded
        }()
        let dayRecords = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(
                on: DayBoundary.logicalDate(for: Date())))
        if dayRecords != storedDayRecords,
           let data = try? JSONEncoder().encode(dayRecords) {
            defaults.set(data, forKey: "pocketLink.dayRecords.v1")
        }
        var dailyNotePhotoData: [String: Data] = [:]
        for (key, record) in dayRecords {
            if let data = DailyNotePhotoStore.loadData(
                fileName: record.dailyPhotoFileName) {
                dailyNotePhotoData[key] = data
            }
        }
        let doneHistory = DoneHistoryStore.load()
        let siteStorage = SavedPageStorageStore.exportAll()
        return CombinedBackup(
            links: linkStore.items,
            settings: settings,
            dayRecords: dayRecords,
            dailyNotePhotoDataByDayKey: dailyNotePhotoData.isEmpty
                ? nil : dailyNotePhotoData,
            doneHistory: doneHistory.isEmpty ? nil : doneHistory,
            siteStorage: siteStorage.isEmpty ? nil : siteStorage)
    }
}

/// Backup settings section for the data settings tab.
struct BackupSettingsSection: View {
    var onRestore: () -> Void = {}
    @ObservedObject private var store = BackupSettingsStore.shared
    @State private var showingFolderPicker = false
    @State private var showingSyncFolderPicker = false

    private static let weekdayNames = ["日曜", "月曜", "火曜", "水曜", "木曜", "金曜", "土曜"]

    var body: some View {
        Section("バックアップ") {
            Button {
                showingFolderPicker = true
            } label: {
                HStack {
                    Label("保存先フォルダ", systemImage: "folder")
                    Spacer()
                    Text(store.folderName ?? "未設定")
                        .foregroundStyle(.secondary)
                }
            }
            Picker("世代数", selection: $store.generations) {
                ForEach([1, 3, 5, 7, 14, 30], id: \.self) { count in
                    Text("\(count)世代").tag(count)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("実行曜日")
                    Spacer()
                    Text(store.weekdays.isEmpty
                         ? "なし"
                         : store.weekdays.sorted()
                            .map { Self.weekdayNames[$0 - 1] }
                            .joined(separator: "・"))
                        .foregroundStyle(.secondary)
                }
                WeekdayToggleRowView(
                    tag: "バックアップ",
                    weekdays: store.weekdays,
                    tint: .accentColor,
                    onToggle: { store.toggleWeekday($0) })
                if store.weekdays.isEmpty {
                    Text("曜日が選ばれていないため、ショートカットでは実行されません。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            Button {
                Task { await store.run(respectWeekday: false) }
            } label: {
                if store.isRunning {
                    Label("バックアップ中", systemImage: "hourglass")
                } else {
                    Label("今すぐバックアップ", systemImage: "externaldrive.badge.plus")
                }
            }
            .disabled(store.isRunning || !store.isConfigured)
            Button { onRestore() } label: {
                Label("リストア", systemImage: "arrow.counterclockwise")
            }
            if let lastSuccessAt = store.lastSuccessAt {
                Text("最後のバックアップ \(lastSuccessAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let lastError = store.lastError {
                Text("失敗: \(lastError)")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Text("ショートカットの「バックアップする（裏）」で、選んだ曜日だけ実行されます。今すぐバックアップは曜日を無視します。古い分は世代数まで減らしますが、このアプリが作ったファイルだけが対象です。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            DisclosureGroup("iCloudへ同期コピー") {
                Button {
                    showingSyncFolderPicker = true
                } label: {
                    HStack {
                        Label("同期コピー先フォルダ", systemImage: "icloud")
                        Spacer()
                        Text(store.syncFolderName ?? "未設定")
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("同期コピーの世代数", selection: $store.syncGenerations) {
                    Text("本体と同じ").tag(0)
                    ForEach([1, 3, 5, 7, 14, 30], id: \.self) { count in
                        Text("\(count)世代").tag(count)
                    }
                }
                Toggle("Wi-Fi時のみ同期コピー", isOn: $store.syncWifiOnly)
                if let lastSyncAt = store.lastSyncAt {
                    Text("最後の同期コピー \(lastSyncAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let lastSyncError = store.lastSyncError {
                    Text("同期コピー失敗: \(lastSyncError)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Text("バックアップのあと、保存先フォルダのバックアップを同期コピー先へ合わせます。Wi-Fi時のみがオンでWi-Fiでないときは飛ばし、次回のバックアップで合わせます。このアプリが作ったファイルだけが対象です。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fileImporter(
            isPresented: $showingFolderPicker,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                store.setFolder(url)
            }
        }
        .fileImporter(
            isPresented: $showingSyncFolderPicker,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                store.setSyncFolder(url)
            }
        }
    }
}
