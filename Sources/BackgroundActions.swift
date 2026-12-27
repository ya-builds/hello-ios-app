import Foundation
import Network
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WebKit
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
    /// Batch parameters from the timeout table (画面/バッチ).
    private static var parameters: UpdateParameters {
        TimeoutSettingsStore.parameters(for: .batch)
    }
    private static var perSiteTimeout: TimeInterval {
        TimeInterval(parameters.updateCheckSeconds)
    }

    static func run(tag: String?, minAgeHours: Int,
                    order: BackgroundSiteCheckOrder) async {
        SiteCheckMarkStore.pruneStale()
        // Shared sites join the list here too, not only when the
        // app opens.
        let importedShared = await MainActor.run {
            ShareSiteImporter.importInboxInBackground(linkStore: LinkStore())
        }
        if importedShared {
            NotificationCenter.default.post(
                name: Notification.Name("pocketLink.notificationsChanged"),
                object: nil)
        }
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

        let novelAutoUpdateIntervals: [String: Int] = {
            guard let data = defaults.data(
                forKey: "pocketLink.novelSettings.v1"),
                  let settings = try? JSONDecoder().decode(
                      NovelSettings.self, from: data),
                  settings.enabled else { return [:] }
            var result: [String: Int] = [:]
            for domain in settings.domains {
                result[domain.lowercased()] =
                    (settings.domainSettings[domain.lowercased()]
                        ?? NovelDomainSettings())
                        .autoUpdateIntervalMinutes
            }
            return result
        }()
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
            // A novel domain set to 更新しない is never
            // auto-updated, in batch either. With an interval,
            // batch uses the shortcut's minAge parameter as-is
            // (no combining with the domain interval).
            if let host = item.url?.host?.lowercased(),
               novelAutoUpdateIntervals[host] == 0 {
                return false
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

        let deadline = now.addingTimeInterval(
            TimeInterval(parameters.overallSeconds))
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
            for _ in 0..<min(max(1, parameters.parallelCount),
                             targets.count) { startNext() }
            while await group.next() != nil {
                startNext()
            }
        }
        // Prefetch only after every update check has settled, in
        // registered (list) order, within the same time budget.
        let targetIDs = Set(targets.map(\.id))
        let prefetchItems = items.filter { item in
            guard targetIDs.contains(item.id) else { return false }
            let timing = item.checkTiming.flatMap(CheckTiming.init(rawValue:)) ?? globalTiming
            switch timing {
            case .always: return true
            case .wifiOnly: return isWiFi
            case .cache, .manual: return false
            }
        }
        if !prefetchItems.isEmpty, Date() < deadline {
            await NovelPrefetchCoordinator.shared.run(
                items: prefetchItems, mode: .batch, deadline: deadline)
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
        let isNovel = await MainActor.run { NovelStore.shared.isNovel(item) }
        var gateToken: String?
        if isNovel, let host = url.host {
            let settings = await MainActor.run {
                NovelStore.shared.domainSettings(forHost: host)
            }
            gateToken = await NovelDomainGate.acquire(
                host: host, settings: settings, priority: .update,
                mode: .batch)
            guard gateToken != nil else { return nil }
        }
        defer {
            if let host = url.host {
                NovelDomainGate.release(host: host, token: gateToken)
            }
        }
        var request = URLRequest(url: url, timeoutInterval: perSiteTimeout)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        var statusCode: Int?
        if let (_, response) = try? await BrowserCookieSession.data(for: request),
           let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
            if http.statusCode == 405 || http.statusCode == 501 {
                var getRequest = URLRequest(url: url, timeoutInterval: perSiteTimeout)
                getRequest.httpMethod = "GET"
                getRequest.cachePolicy = .reloadIgnoringLocalCacheData
                if let (_, getResponse) = try? await BrowserCookieSession.data(for: getRequest),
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
        if isNovel {
            await NovelStore.shared.checkNextEpisode(item, mode: .batch)
        }
        return true
    }

    private static func applyResult(itemID: UUID, checkedAt: Date, broken: Bool) {
        // Re-read the latest centre data right before saving, so
        // foreground state (opened / read progress) is never
        // clobbered; only the check-result fields change.
        guard CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        // One transaction across read-modify-write: parallel
        // checks finishing together must not clobber each
        // other's result.
        try? CoreDatabase.transaction {
            var data = CoreDatabase.loadLinkData()
            guard data.hasData,
                  let index = data.items.firstIndex(
                      where: { $0.id == itemID }) else { return }
            data.items[index].lastCheckedAt = checkedAt
            data.items[index].isLinkBroken = broken
            CoreDatabase.saveLinkData(data)
        }
    }

    private static func loadItems() -> [LinkItem] {
        let data = CoreDatabase.loadLinkData()
        // Before the first database exists, the initial sites
        // are the targets, as when no stored items existed.
        return data.hasData ? data.items : LinkStore.defaults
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
        let overrides = CoreDatabase.loadDayPeriods()
        return Set(selections(defaults: defaults).filter {
            $0.value.matches(logicalDay, overrides: overrides)
        }.keys)
    }

    static func tagDisplayOrder(categories: [String],
                                defaults: UserDefaults = .standard) -> [String] {
        _ = defaults
        let valid = Set(["すべて", "なし"] + categories)
        var order: [String] = []
        // Tag order is centre data in the database now.
        for tag in CoreDatabase.loadTagDisplayOrder(
            categories: categories)
        where valid.contains(tag) && !order.contains(tag) {
            order.append(tag)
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

// MARK: - Pending widget / Watch actions (shared background path)

/// Applies queued widget and Watch actions without opening the app.
/// This is the background counterpart of ContentView's
/// applyPendingWidgetActions / applyPendingWatchActions, minus
/// points: awarding/revoking points stays a foreground moment (the
/// user wants to see points increase when the app opens), and
/// reconcilePoints on the next open awards completions applied
/// here from their done/completed timestamps. An undo applied here
/// clears those timestamps, so no point is awarded for it later;
/// a point already awarded in the foreground for an entry undone
/// here is revoked on the next open only for the all-done bonus,
/// matching the foreground undo path's bonus handling as closely
/// as stored data allows.
///
/// Face ID lock: the foreground holds pending actions until
/// unlock, and a background process cannot know whether the app
/// is currently unlocked, so with the lock on nothing is drained
/// here and the actions wait for the next unlock, as before.
@MainActor
enum BackgroundPendingActions {
    /// Returns true when anything was applied.
    @discardableResult
    static func apply(linkStore: LinkStore, taskStore: TaskStore) -> Bool {
        guard !AppLockStore.currentConfig().enabled else { return false }
        var applied = false
        applied = applyWatchActions(linkStore: linkStore,
                                    taskStore: taskStore) || applied
        applied = applyWidgetActions(linkStore: linkStore,
                                     taskStore: taskStore) || applied
        return applied
    }

    private static func applyWatchActions(linkStore: LinkStore,
                                          taskStore: TaskStore) -> Bool {
        let actions = WatchSyncManager.shared.drainPendingActions()
        guard !actions.isEmpty else { return false }
        for action in actions.sorted(by: { $0.createdAt < $1.createdAt }) {
            if action.entryID == "pomodoro" {
                let current = PomodoroStore.loadEffectiveState()
                if let base = action.basePomodoroUpdatedAt,
                   current.updatedAt > base {
                    continue
                }
                _ = PomodoroStore.perform(action: action.action,
                                          at: action.createdAt)
            } else if action.entryID.hasPrefix("site-"),
               let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
               let item = linkStore.items.first(where: { $0.id == id }) {
                if action.action == "start" {
                    linkStore.startToday(item, at: action.createdAt)
                } else if action.action == "done" {
                    linkStore.setDoneToday(item, true, at: action.createdAt)
                } else if action.action == "skip" {
                    linkStore.setSkippedToday(item, true, at: action.createdAt)
                }
            } else if action.entryID.hasPrefix("task-"),
                      let id = UUID(uuidString: String(action.entryID.dropFirst(5))) {
                applyTaskAction(occurrenceID: id, action: action.action,
                                at: action.createdAt, taskStore: taskStore)
            }
        }
        return true
    }

    private static func applyWidgetActions(linkStore: LinkStore,
                                           taskStore: TaskStore) -> Bool {
        let actions = PhoneWidgetSync.drainPendingActions()
        guard !actions.isEmpty else { return false }
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        for action in actions.sorted(by: { $0.createdAt < $1.createdAt }) {
            let actionDay = boundary.logicalDate(for: action.createdAt)
            if action.entryID.hasPrefix("site-"),
               let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
               let item = linkStore.items.first(where: { $0.id == id }) {
                if action.action == "start" {
                    if actionDay == logicalToday {
                        linkStore.startToday(item, at: action.createdAt)
                    }
                } else if actionDay == logicalToday {
                    if action.action == "done" {
                        linkStore.setDoneToday(item, true, at: action.createdAt)
                    } else if action.action == "skip" {
                        linkStore.setSkippedToday(item, true, at: action.createdAt)
                    } else if action.action == "pause" {
                        _ = linkStore.pauseToday(item, at: action.createdAt)
                    } else if action.action == "undoDone" {
                        linkStore.setDoneToday(item, false, at: action.createdAt)
                        if let startedAt = action.restoreStartedAt {
                            linkStore.startToday(item, at: startedAt)
                        }
                    } else if action.action == "undoSkip" {
                        linkStore.setSkippedToday(item, false)
                        if let startedAt = action.restoreStartedAt {
                            linkStore.startToday(item, at: startedAt)
                        }
                    }
                }
            } else if action.entryID.hasPrefix("task-future-") {
                let rest = String(action.entryID.dropFirst("task-future-".count))
                let parts = rest.split(separator: "-")
                if let epochText = parts.last, let epoch = Double(epochText) {
                    let definitionText = rest.dropLast(epochText.count + 1)
                    if let definitionID = UUID(uuidString: String(definitionText)) {
                        let scheduledDay = Calendar.current.startOfDay(
                            for: Date(timeIntervalSince1970: epoch))
                        if let occurrenceID = taskStore.ensureOccurrence(
                            definitionID: definitionID,
                            scheduledDay: scheduledDay) {
                            applyTaskAction(occurrenceID: occurrenceID,
                                            action: action.action,
                                            at: action.createdAt,
                                            restoreStartedAt: action.restoreStartedAt,
                                            taskStore: taskStore)
                        }
                    }
                }
            } else if action.entryID.hasPrefix("task-"),
                      let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
                      taskStore.occurrences.contains(where: {
                          $0.id == id && $0.status != .deleted
                      }) {
                applyTaskAction(occurrenceID: id, action: action.action,
                                at: action.createdAt,
                                restoreStartedAt: action.restoreStartedAt,
                                taskStore: taskStore)
            }
        }
        return true
    }

    private static func applyTaskAction(occurrenceID: UUID, action: String,
                                        at date: Date,
                                        restoreStartedAt: Date? = nil,
                                        taskStore: TaskStore) {
        switch action {
        case "start":
            taskStore.start(occurrenceID: occurrenceID, at: date)
        case "pause":
            _ = taskStore.pause(occurrenceID: occurrenceID, at: date)
        case "done":
            taskStore.complete(occurrenceID: occurrenceID, at: date)
        case "skip":
            taskStore.skip(occurrenceID: occurrenceID, at: date)
        case "undoDone", "undoSkip":
            taskStore.reopen(occurrenceID: occurrenceID)
            if let restoreStartedAt {
                taskStore.start(occurrenceID: occurrenceID, at: restoreStartedAt)
            }
        default:
            break
        }
    }
}

// MARK: - Yesterday's day record (day rollover)

/// Finalises yesterday's day record at rollover, from the stored
/// done/skipped timestamps and task occurrences, so the record
/// calendar and stamp judgement are right even when the app was
/// not opened after yesterday's completions. Today's record is
/// left to the foreground / backup refresh as before.
@MainActor
enum BackgroundDayRecordSaver {
    static func saveYesterday(linkStore: LinkStore, taskStore: TaskStore) {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let calendar = Calendar.current
        guard let yesterday = calendar.date(byAdding: .day, value: -1,
                                            to: logicalToday) else { return }
        var records = CoreDatabase.loadDayRecords()
        let key = DayRecordRefresher.dayKey(forLogicalDay: yesterday)
        let badgeTags = BackgroundBadgeTargets.tags(on: yesterday)
        func inScope(_ item: LinkItem) -> Bool {
            badgeTags.contains("すべて")
                || (badgeTags.contains("なし") && item.tagNames.isEmpty)
                || !badgeTags.isDisjoint(with: Set(item.tagNames))
        }
        func wasOn(_ date: Date?) -> Bool {
            guard let date else { return false }
            return boundary.logicalDate(for: date) == yesterday
        }
        let targets = linkStore.items.filter {
            $0.isArchived != true && !$0.isOptionalSite && inScope($0)
        }
        let optionalTargets = linkStore.items.filter {
            $0.isArchived != true && $0.isOptionalSite && inScope($0)
        }
        // Yesterday's occurrences are judged by their
        // display definition: a finished one by its frozen
        // version, and one left behind by a deleted
        // definition still counts in yesterday's record.
        let displayDefinitions =
            taskStore.displayDefinitionsByOccurrenceID()
        let taskOccurrences = taskStore.occurrences.filter { occurrence in
            guard occurrence.effectiveDay == yesterday,
                  occurrence.status != .deleted,
                  let definition = displayDefinitions[occurrence.id]
            else { return false }
            return badgeTags.contains("すべて")
                || badgeTags.contains(EffectiveTaskValues(
                    definition: definition, occurrence: occurrence).tag)
        }
        let existing = records[key]
        let record = DayRecord(
            doneCount: targets.filter { wasOn($0.doneAt) }.count
                + taskOccurrences.filter { $0.status == .completed }.count,
            targetCount: targets.count + taskOccurrences.count,
            hasSkipped: targets.contains { wasOn($0.skippedAt) }
                || taskOccurrences.contains { $0.status == .skipped },
            memo: existing?.memo,
            bonusCount: optionalTargets.filter { wasOn($0.doneAt) }.count,
            dailyPhotoFileName: existing?.dailyPhotoFileName,
            expiredCount: taskOccurrences.filter {
                $0.status == .expired
            }.count)
        // Do not invent an empty record for a day with no targets
        // and no existing record.
        guard existing != nil || record.targetCount > 0 else { return }
        guard records[key] != record else { return }
        records[key] = record
        if CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists {
            CoreDatabase.saveDayRecords(records)
        }
    }
}

// MARK: - Watch snapshot (background)

/// Publishes the Watch snapshot from stored data, the background
/// counterpart of ContentView.watchSnapshot. WatchSyncManager
/// itself stays silent when no Watch app is installed.
@MainActor
enum BackgroundWatchPublisher {
    static func publish(linkStore: LinkStore, taskStore: TaskStore) {
        let defaults = UserDefaults.standard
        let todayOnly = defaults.string(forKey: "pocketLink.watchScope") == "today"
        let includeOptional = defaults.object(
            forKey: "pocketLink.watchIncludeOptional") == nil
            ? true : defaults.bool(forKey: "pocketLink.watchIncludeOptional")
        let badgeTags = BackgroundBadgeTargets.tags(
            on: DayBoundary.logicalDate(for: Date()))
        func inScope(_ item: LinkItem) -> Bool {
            badgeTags.contains("すべて")
                || (badgeTags.contains("なし") && item.tagNames.isEmpty)
                || !badgeTags.isDisjoint(with: Set(item.tagNames))
        }
        let sitePool = linkStore.items.filter { item in
            guard item.isArchived != true,
                  includeOptional || !item.isOptionalSite else { return false }
            return !todayOnly || inScope(item)
        }
        let remainingSites = sitePool.filter {
            !$0.isDoneToday && !$0.isSkippedToday
        }
        let sortMode = defaults.string(forKey: "pocketLink.sortMode") ?? "near"
        let sortedSites: [LinkItem]
        switch sortMode {
        case "recent":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast)
            }
        case "oldestChecked":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
            }
        case "name":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "added":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
        default:
            let order = Dictionary(uniqueKeysWithValues:
                linkStore.sortedItems.enumerated().map { ($1.id, $0) })
            sortedSites = remainingSites.sorted {
                (order[$0.id] ?? 0) < (order[$1.id] ?? 0)
            }
        }
        let taskPool = taskStore.visibleCards().filter { card in
            !todayOnly || badgeTags.contains("すべて")
                || badgeTags.contains(card.effective.tag)
        }
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let taskCandidates = taskPool.filter(\.isPending).map { card in
            WatchEntryOrderingCandidate(
                entry: WatchEntry(
                    id: "task-\(card.id.uuidString)",
                    kind: "task",
                    title: card.effective.text,
                    memo: card.effective.memo,
                    tag: card.effective.tag,
                    startedAt: card.occurrence.startedAt,
                    estimateMinutes: card.effective.estimateMinutes,
                    startTimeText: card.effective.hasStartTime
                        ? card.effective.timeText : nil),
                scheduledStartAt: card.effective.scheduledStartDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                deadlineAt: card.effective.deadlineDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                isCandidate: card.occurrence.startedAt == nil)
        }
        let siteCandidates = sortedSites.map { item in
            WatchEntryOrderingCandidate(
                entry: WatchEntry(
                    id: "site-\(item.id.uuidString)",
                    kind: "site",
                    title: item.title,
                    memo: item.memo ?? "",
                    tag: item.tagNames.first ?? "",
                    startedAt: item.isStartedToday ? item.startedAt : nil,
                    estimateMinutes: item.estimateMinutes,
                    startTimeText: item.startTimeText),
                scheduledStartAt: item.scheduledStart(
                    on: logicalToday, boundary: boundary),
                deadlineAt: nil,
                isCandidate: !item.isStartedToday && item.hasStartTime)
        }
        let candidates = taskCandidates + siteCandidates
        let entries: [WatchEntry]
        if sortMode == "near" {
            let settings = PomodoroStore.loadSettings()
            entries = WatchEntryOrdering.nearOrdered(
                candidates,
                rangeMinutes: settings.remainingNearMinutes,
                priority: settings.remainingNearPriority)
        } else {
            entries = candidates.map(\.entry)
        }
        let dayRecords = CoreDatabase.loadDayRecords()
        let record = dayRecords[
            DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]
        var note = DailyNoteDisplaySnapshot(
            logicalDay: logicalToday,
            memo: record?.memo ?? "",
            photoFileName: record?.dailyPhotoFileName)
        if let fileName = note.photoFileName,
           let image = DailyNotePhotoStore.loadImage(fileName: fileName) {
            let maxSide: CGFloat = 240
            let scale = min(1, maxSide / max(image.size.width, image.size.height))
            let target = CGSize(width: max(1, image.size.width * scale),
                                height: max(1, image.size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: target)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: target))
            }
            note.photoData = resized.jpegData(compressionQuality: 0.7)
        }
        WatchSyncManager.shared.activate()
        WatchSyncManager.shared.publish(WatchSnapshot(
            generatedAt: Date(),
            scope: todayOnly ? "today" : "all",
            includeOptional: includeOptional,
            entries: entries,
            pomodoro: WatchPomodoroSnapshot(
                state: PomodoroStore.loadEffectiveState(),
                settings: PomodoroStore.loadSettings()),
            healthSteps: HealthStepsStore().displaySnapshot(boundary: boundary),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
            dailyNote: note,
            hideTitles: AppLockStore.currentConfig().hidesWatchTitles))
    }
}

// MARK: - Weather task creation (shared)

/// Creates today's one-off weather task. Shared by the foreground
/// check and the day-rollover Shortcut so both make exactly the
/// same task: 1回だけ, deadline at the end of the day with
/// automatic expiry, start time and tag from the weather settings.
@MainActor
enum WeatherTaskCreator {
    static func create(kind: WeatherTaskKind, logicalDay: Date,
                       memo: String, title: String,
                       linkStore: LinkStore, taskStore: TaskStore,
                       weather: WeatherTaskStore) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: logicalDay)
        // The same kind for the day counts as existing whatever
        // place name the title carries (or none, made by hand).
        // A repeating definition with the same title also counts,
        // so a weather task that somehow became a repeat is not
        // duplicated; it is left as the user has it.
        let alreadyExists = taskStore.definitions.contains { definition in
            (definition.text == title
                || definition.text == kind.title
                || definition.text.hasPrefix("\(kind.title)（"))
                && (calendar.startOfDay(for: definition.startDay) == day
                    || definition.repeatKind != .once)
        }
        if alreadyExists { return true }
        let taskTags = linkStore.categories.filter { taskStore.isTaskTag($0) }
        var tag = weather.taskTag.flatMap {
            taskTags.contains($0) ? $0 : nil
        } ?? taskTags.first
        if tag == nil {
            var name = "タスク"
            var suffix = 2
            while linkStore.categories.contains(name) {
                name = "タスク\(suffix)"
                suffix += 1
            }
            linkStore.addCategory(name)
            taskStore.setKind(.task, for: name)
            tag = name
        }
        guard let tag else { return false }
        taskStore.upsertDefinition(TaskDefinition(
            tag: tag,
            text: title,
            memo: memo,
            hour: weather.startHour,
            minute: weather.startMinute,
            repeatKind: .once,
            startDay: day,
            endDay: day,
            isEnabled: false,
            hasStartTime: weather.startTimeEnabled,
            deadlineKind: .endOfDay,
            autoExpire: true))
        return true
    }
}

// MARK: - Share-sheet inbox import (shared)

/// Imports sites added through the share sheet. One component
/// for the foreground and every background update, so a shared
/// site appears without waiting for the app to open. With Face
/// ID lock on, background import waits for unlock like pending
/// widget actions do.
@MainActor
enum ShareSiteImporter {
    @discardableResult
    static func importInbox(linkStore: LinkStore,
                            confirmation: Bool,
                            lockEnabled: Bool) -> Bool {
        let entries = ShareSiteStore.loadInbox()
        guard !entries.isEmpty else {
            publishCatalog(linkStore: linkStore,
                           confirmation: confirmation,
                           lockEnabled: lockEnabled)
            return false
        }
        var known = Set(linkStore.items.map {
            ShareSiteStore.normalizedURLString($0.urlString)
        })
        var imported = false
        for entry in entries.sorted(by: { $0.createdAt < $1.createdAt }) {
            let normalized = ShareSiteStore.normalizedURLString(entry.urlString)
            guard !known.contains(normalized),
                  let url = URL(string: entry.urlString),
                  ShareSiteStore.isSupportedScheme(url) else { continue }
            known.insert(normalized)
            linkStore.upsert(LinkItem(
                title: entry.title,
                urlString: entry.urlString,
                category: entry.tags.first,
                tags: entry.tags,
                createdAt: entry.createdAt
            ))
            imported = true
        }
        ShareSiteStore.removeFromInbox(ids: Set(entries.map(\.id)))
        publishCatalog(linkStore: linkStore,
                       confirmation: confirmation,
                       lockEnabled: lockEnabled)
        return imported
    }

    static func publishCatalog(linkStore: LinkStore,
                               confirmation: Bool,
                               lockEnabled: Bool) {
        ShareSiteStore.saveCatalog(ShareSiteCatalog(
            urls: linkStore.items.map(\.urlString),
            tags: linkStore.categories,
            confirmation: confirmation,
            updatedAt: Date(),
            lockEnabled: lockEnabled
        ))
    }

    /// Background entry: settings come from stored values.
    @discardableResult
    static func importInboxInBackground(linkStore: LinkStore) -> Bool {
        let lock = AppLockStore.currentConfig()
        guard !lock.enabled else { return false }
        let defaults = UserDefaults.standard
        let confirmation = defaults.bool(
            forKey: "pocketLink.shareSite.confirmation")
        return importInbox(linkStore: linkStore,
                           confirmation: confirmation,
                           lockEnabled: lock.enabled)
    }
}

// MARK: - Background notification rebuild

/// Rebuilds remaining notifications and reminders from stored
/// data within the 64 pending-request limit, in the same
/// priority order as the foreground: reminders/signing/backup
/// are estimated first, remaining notifications use the rest,
/// and reminders are then capped to what is left. Reminder
/// conditions are judged from the same context, so the
/// background and foreground never disagree. Used by the home
/// screen update, day rollover, and after automatic cleanup.
@MainActor
enum BackgroundNotificationUpdater {
    static func rebuild(linkStore: LinkStore,
                        taskStore: TaskStore) async {
        let notificationStore = RemainingNotificationStore()
        let reminderStore = ReminderStore()
        let context = RemainingNotificationContext(
            items: linkStore.items,
            badgeDaySelectionsByTag: BackgroundBadgeTargets.selections(),
            dayPeriodOverrides: CoreDatabase.loadDayPeriods(),
            taskCards: taskStore.visibleCards(),
            taskDefinitions: taskStore.definitions,
            displayDefinitionsByOccurrenceID:
                taskStore.displayDefinitionsByOccurrenceID(),
            definitionsIncludingDeleted:
                taskStore.definitionsIncludingDeleted,
            taskOccurrences: taskStore.occurrences,
            taskTags: Set(linkStore.categories.filter { taskStore.isTaskTag($0) }),
            tagOrder: BackgroundBadgeTargets.tagDisplayOrder(
                categories: linkStore.categories),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes
        )
        reminderStore.notificationsEnabled = notificationStore.masterEnabled
        reminderStore.updateConditionResults(
            context: context,
            notificationStore: notificationStore)
        let pomodoroCount = await UNUserNotificationCenter.current()
            .pendingNotificationRequests()
            .filter { $0.identifier == "pomodoro.phaseEnd" }.count
        let remainingBudget = max(
            0, 64 - reminderStore.estimatedPendingCount - pomodoroCount)
        let scheduledRemaining = await notificationStore.schedule(
            context: context, budget: remainingBudget)
        reminderStore.pendingLimit = max(
            0, 64 - scheduledRemaining - pomodoroCount)
        reminderStore.notificationsEnabled = notificationStore.masterEnabled
        await reminderStore.scheduleAll(requestPermission: false)
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
    }
}

// MARK: - Home screen update (ホーム画面を更新する（裏）)

/// Refreshes the badge, widget snapshot, notifications and Live
/// Activities from stored data, without opening the app. This is
/// the background counterpart of ContentView.refreshNotifications
/// plus updateBadge, reading settings from UserDefaults.
@MainActor
enum BackgroundHomeUpdater {
    /// Rebuilds badge/notifications/widget/Watch/Live Activities
    /// after an action that arrived while the app UI is not alive
    /// (Watch action, notification action, Live Activity button).
    /// When the app is active, ContentView's observers do the same
    /// refresh from the live stores, so this stays out of the way.
    static func runIfAppNotActive() async {
        guard UIApplication.shared.applicationState != .active else { return }
        await run()
    }

    static func run() async {
        let linkStore = LinkStore()
        let taskStore = TaskStore(generateOnInit: false)
        ShareSiteImporter.importInboxInBackground(linkStore: linkStore)
        // Reflect widget / Watch taps first, then generate today's
        // occurrences, so everything below shows the latest state.
        BackgroundPendingActions.apply(linkStore: linkStore,
                                       taskStore: taskStore)
        if taskStore.generateOccurrences() {
            PomodoroStore.perform(action: "end")
        }
        let notificationStore = RemainingNotificationStore()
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
                && (todayTags.contains("すべて") || todayTags.contains($0.effective.tag))
        }.count
        try? await UNUserNotificationCenter.current()
            .setBadgeCount(siteCount + taskCount)
        SurfaceActionReconciler.recordBadge(
            count: siteCount + taskCount,
            entryIDs: badgeCountMode == "none" ? []
                : linkStore.items.filter { item in
                    item.isArchived != true && !item.isOptionalSite && inScope(item)
                        && !item.isDoneToday && !item.isSkippedToday
                        && (badgeCountMode == "incomplete"
                            || !(item.lastOpenedAt.map {
                                DayBoundary.isSameLogicalDay($0, Date())
                            } ?? false))
                }.map { "site-\($0.id.uuidString)" }
                + taskStore.targetCards().filter {
                    $0.isPending
                        && (todayTags.contains("すべて") || todayTags.contains($0.effective.tag))
                }.map { "task-\($0.id.uuidString)" }
        )

        // Widget snapshot
        publishWidgetSnapshot(linkStore: linkStore, taskStore: taskStore)

        // Watch snapshot (silent when no Watch app is installed)
        BackgroundWatchPublisher.publish(linkStore: linkStore,
                                         taskStore: taskStore)

        // Live Activities
        PomodoroStore.saveNotificationEnabled(notificationStore.masterEnabled)
        PomodoroStore.schedulePhaseEndNotification(
            for: PomodoroStore.loadEffectiveState())
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        await StartedEntryLiveActivityActionHandler.syncCurrentStoredAndWait()

        // Notifications
        await BackgroundNotificationUpdater.rebuild(
            linkStore: linkStore, taskStore: taskStore)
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
        let sortMode = string("pocketLink.sortMode", "near")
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

        // Today's finished count and target total for the
        // fixed-text %6 / %7 values, recomputed exactly like
        // the screen does so the two snapshot paths agree.
        let storedDayRecords = CoreDatabase.loadDayRecords()
        let todayRecordForCounts = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(on: logicalToday)
        )[DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]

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
                        title: card.effective.text, memo: card.effective.memo,
                        tags: [card.effective.tag], isOptional: false,
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(card.effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime
                            ? card.effective.timeText : nil))
                }
            } else {
                for card in taskStore.visibleCards().filter({ card in
                    guard card.isPending else { return false }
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
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(card.effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime
                            ? card.effective.timeText : nil))
                }
                for occurrence in taskStore.occurrences
                where occurrence.status == .pending
                    && occurrence.effectiveDay == logicalDay
                    && !entries.contains(where: {
                        $0.id == "task-\(occurrence.id.uuidString)"
                    }) {
                    // A real occurrence is shown with its
                    // display definition, so a future pending
                    // occurrence left behind by a deleted
                    // definition still appears instead of
                    // dropping out of the widget.
                    guard let definition = taskStore
                        .displayDefinition(for: occurrence)
                    else { continue }
                    let effective = EffectiveTaskValues(
                        definition: definition, occurrence: occurrence)
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(occurrence.id.uuidString)", kind: "task",
                        title: effective.text, memo: effective.memo,
                        tags: [effective.tag], isOptional: false,
                        isTodayTarget: badgeTags.contains("すべて")
                            || badgeTags.contains(effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: occurrence.startedAt,
                        estimateMinutes: effective.estimateMinutes,
                        startTimeText: effective.hasStartTime
                            ? effective.timeText : nil))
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
                    && TaskStore.isScheduled(definition, on: logicalDay) {
                    let existing = taskStore.occurrences.first {
                        $0.definitionID == definition.id
                            && !$0.manuallyCreated
                            && calendar.startOfDay(for: $0.scheduledDay) == logicalDay
                    }
                    if let existing {
                        guard existing.status == .pending,
                              !entries.contains(where: {
                                  $0.id == "task-\(existing.id.uuidString)"
                              }) else { continue }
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
                            isTodayTarget: badgeTags.contains("すべて")
                                || badgeTags.contains(effective.tag),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            startedAt: existing.startedAt,
                            estimateMinutes: effective.estimateMinutes,
                            startTimeText: effective.hasStartTime
                                ? effective.timeText : nil))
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
                    startTimeText: item.startTimeText,
                    scheduledStartAt: item.scheduledStart(
                        on: logicalDay, boundary: boundary)))
            }
            days.append(PhoneWidgetDay(
                logicalDay: logicalDay,
                validFrom: boundary.actualStart(ofLogicalDay: logicalDay),
                entries: taskStore.enrichWidgetEntries(
                    entries, logicalDay: logicalDay, boundary: boundary),
                doneCount: offset == 0
                    ? todayRecordForCounts?.doneCount : nil,
                targetCount: offset == 0
                    ? todayRecordForCounts?.targetCount : nil))
        }

        let rewardPoints = RewardPointsStore()
        let healthSteps = HealthStepsStore()
        let dayRecords = CoreDatabase.loadDayRecords()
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
    /// Include the in-app browser's cookies (login state) in
    /// backups. Defaults to off; the settings screen warns that
    /// a leaked file would let someone reuse the logins.
    @Published var includeCookies: Bool {
        didSet {
            UserDefaults.standard.set(
                includeCookies, forKey: "pocketLink.autoBackup.includeCookies")
        }
    }
    /// Run the orphan cleanup automatically after a successful
    /// backup. Defaults to off; the cleanup itself decides
    /// whether it is allowed to delete anything.
    @Published var cleanupAfterBackup: Bool {
        didSet {
            UserDefaults.standard.set(
                cleanupAfterBackup,
                forKey: "pocketLink.autoBackup.cleanupAfterBackup")
        }
    }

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
        includeCookies = defaults.bool(
            forKey: "pocketLink.autoBackup.includeCookies")
        cleanupAfterBackup = defaults.bool(
            forKey: "pocketLink.autoBackup.cleanupAfterBackup")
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
        includeCookies = false
        cleanupAfterBackup = false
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

    /// Applies the include-cookies setting restored from a
    /// backup. A nil value (older backup) means off.
    func importIncludeCookies(_ include: Bool?) {
        includeCookies = include ?? false
    }

    /// Applies the cleanup-after-backup setting restored from a
    /// backup. A nil value (older backup) means off.
    func importCleanupAfterBackup(_ value: Bool?) {
        cleanupAfterBackup = value ?? false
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
            let data = try await CombinedBackupBuilder
                .makeCombinedBackupData()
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
        // Count the backup reminder from this backup right away,
        // so the old schedule does not fire before the app is
        // opened again. Only that one notification is rebuilt.
        await ReminderStore().rescheduleBackupReminder()
        // Sync copy runs only after the main backup succeeded.
        // Its failure never turns the backup itself into a failure.
        await runSyncCopyIfNeeded()
        // Automatic orphan cleanup also runs only after the
        // backup succeeded (manual and Shortcut alike, since
        // both come through here) and only when the setting is
        // on. It handles its own failures, so it can never turn
        // the backup itself into a failure.
        if cleanupAfterBackup {
            OrphanCleanup.runAutomaticAfterBackupIfAllowed()
            // Cleanup targets may have disappeared, so reminder
            // conditions are judged again. In the foreground
            // ContentView refreshes from its live stores;
            // in the background the stored-data rebuild does it.
            if UIApplication.shared.applicationState == .active {
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.notificationsChanged"),
                    object: nil)
            } else {
                await BackgroundNotificationUpdater.rebuild(
                    linkStore: LinkStore(),
                    taskStore: TaskStore(generateOnInit: false))
            }
        }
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
    ) async throws -> Data {
        let combined = await makeCombinedBackup(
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
    ) async -> CombinedBackup {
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
        // The shared novel store may predate the database
        // (created by a background entrance before the first
        // launch flow, or while a contradiction protected
        // the novel unit); align it before its positions are
        // written into the backup.
        novelStore.resyncFromDatabaseIfReadable()
        // Centre-data fields are filled here, explicitly,
        // from the same stores the rest of the backup comes
        // from, so the exported file never depends on the
        // encode-time safety net in ContentView. An empty
        // array below is the real value (none pending, no
        // deleted tags), not a placeholder: it stays
        // distinct from an older backup that never recorded
        // the field. Deleted tags stay nil only when the
        // database could not be read, so "none" is never
        // claimed for a database that was not seen.
        var taskBackup = taskStore.exportBackup()
        if taskBackup.definitionArchive == nil {
            // `exportBackup` embeds the archive (deleted
            // definitions, frozen versions and the photos
            // they and the occurrences' photo overrides
            // reference); this only guarantees it is present.
            taskBackup.definitionArchive =
                taskStore.exportDefinitionArchiveBackup()
        }
        let deletedTags = CoreDatabase.deletedTagsFromSnapshot()
        let notificationSettings = notificationStore.settings
        let dayPeriods = CoreDatabase.loadDayPeriods()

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
            sortMode: string("pocketLink.sortMode", "near"),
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
            hideEmptyTags: bool("pocketLink.hideEmptyTags", false),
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
                listOverdueColor: string(
                    "pocketLink.listOverdueColor",
                    RemainingOverdueColor.lightRed.rawValue),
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
                futureRepeatPreviewEnabled: bool(
                    "pocketLink.futureRepeatPreviewEnabled", false),
                futureRepeatPreviewDays:
                    FutureRepeatPreviewSettings.normalized(
                        defaults.object(
                            forKey: "pocketLink.futureRepeatPreviewDays")
                            as? Int),
                pomodoro: PomodoroStore.loadSettings(),
                health: healthSteps.exportState(),
                weather: weatherTasks.exportState(),
                timeouts: TimeoutSettingsStore.load()
            ),
            tasks: taskBackup,
            notifications: NotificationBackup(
                masterEnabled: notificationSettings.masterEnabled,
                snoozeMinutes: notificationSettings.snoozeMinutes,
                rules: notificationSettings.rules,
                signingManualExpiry: reminderStore.manualExpiry,
                backupEnabled: reminderStore.backupEnabled,
                backupDays: reminderStore.backupDays,
                backupHour: reminderStore.backupHour,
                backupMinute: reminderStore.backupMinute,
                clearYesterdayDeliveredNotifications:
                    notificationSettings
                        .clearsYesterdayDeliveredNotifications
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
                wifiOnly: bool("pocketLink.autoBackup.syncWifiOnly", true)),
            backupIncludeCookies: bool(
                "pocketLink.autoBackup.includeCookies", false),
            backupCleanupAfterBackup: bool(
                "pocketLink.autoBackup.cleanupAfterBackup", false),
            deletedTags: deletedTags
        )

        // Today's record and past expired counts are recomputed
        // exactly like the screen does, even when the app has not
        // been opened today, and written back so the stored
        // records and the backup agree.
        let storedDayRecords = CoreDatabase.loadDayRecords()
        let dayRecords = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(
                on: DayBoundary.logicalDate(for: Date())))
        if dayRecords != storedDayRecords,
           CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists {
            CoreDatabase.saveDayRecords(dayRecords)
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
        // Cookies only when the user opted in. An empty array
        // (opted in, but none stored) stays distinct from nil
        // (not included), so restore can tell them apart.
        let cookies: [BackupCookie]? =
            bool("pocketLink.autoBackup.includeCookies", false)
                ? await BackupCookieStore.exportCookies()
                : nil
        return CombinedBackup(
            links: linkStore.items,
            settings: settings,
            dayRecords: dayRecords,
            dailyNotePhotoDataByDayKey: dailyNotePhotoData.isEmpty
                ? nil : dailyNotePhotoData,
            doneHistory: doneHistory.isEmpty ? nil : doneHistory,
            siteStorage: siteStorage.isEmpty ? nil : siteStorage,
            cookies: cookies,
            // Sites inside their deletion-undo window travel
            // with the backup and restore back into the
            // pending list, never the visible one.
            deletionPendingLinks: linkStore.deletionPendingItems)
    }
}

/// Export / import of the in-app browser's cookies
/// (WKWebsiteDataStore.default(), the same store the saved-page
/// browser uses) for backups. Only used when the user opted in
/// with the include-cookies setting.
@MainActor
enum BackupCookieStore {
    static func exportCookies() async -> [BackupCookie] {
        let cookies: [HTTPCookie] = await withCheckedContinuation {
            continuation in
            WKWebsiteDataStore.default().httpCookieStore
                .getAllCookies { continuation.resume(returning: $0) }
        }
        return cookies.map { cookie in
            BackupCookie(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain,
                path: cookie.path,
                expiresAt: cookie.expiresDate,
                isSecure: cookie.isSecure,
                isHTTPOnly: cookie.isHTTPOnly)
        }
    }

    /// Restores cookies from a backup. Replace deletes every
    /// current cookie first; add keeps current ones and
    /// overwrites same name/domain/path ones. Note: HTTPCookie
    /// created from properties cannot be marked HttpOnly, so a
    /// restored cookie that was HttpOnly becomes readable from
    /// page scripts until the site sets it again.
    static func importCookies(_ cookies: [BackupCookie],
                              replace: Bool) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        if replace {
            let current: [HTTPCookie] = await withCheckedContinuation {
                continuation in
                store.getAllCookies { continuation.resume(returning: $0) }
            }
            for cookie in current {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.delete(cookie) { continuation.resume() }
                }
            }
        }
        for backup in cookies {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: backup.name,
                .value: backup.value,
                .domain: backup.domain,
                .path: backup.path.isEmpty ? "/" : backup.path,
            ]
            if let expiresAt = backup.expiresAt {
                properties[.expires] = expiresAt
            }
            if backup.isSecure {
                properties[.secure] = "TRUE"
            }
            guard let cookie = HTTPCookie(properties: properties)
            else { continue }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(cookie) { continuation.resume() }
            }
        }
    }
}

/// Backup settings section for the data settings tab.
struct BackupSettingsSection: View {
    var onRestore: () -> Void = {}
    /// Opens the same file picker; a generic task import file
    /// is routed to its add-only preview by its format name.
    var onImportTasks: () -> Void = {}
    /// Called when leaving the cleanup screen (which deletes
    /// unused frozen versions directly in the database) and
    /// when a backup run from this screen finishes (it works
    /// on fresh stores and may run automatic cleanup), so
    /// the caller can reload its live stores before they
    /// save anything back over those changes.
    var onCleanupFinished: @MainActor () -> Void = {}
    @ObservedObject private var store = BackupSettingsStore.shared
    @State private var showingFolderPicker = false
    @State private var showingSyncFolderPicker = false
    /// Orphan-cleanup count / size for the row below. Loaded
    /// when the row appears (and after a backup finishes), not
    /// on every render, since it scans the stored files.
    @State private var cleanupSummary: OrphanCleanup.Summary?

    private var cleanupSummaryText: String {
        guard let cleanupSummary else { return "確認中" }
        let size = ByteCountFormatter.string(
            fromByteCount: cleanupSummary.totalBytes,
            countStyle: .file)
        return "\(cleanupSummary.count)件・\(size)"
    }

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
                Text("実行曜日")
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
            Button { onImportTasks() } label: {
                Label("タスクを取り込む", systemImage: "square.and.arrow.down")
            }
            Text("タスク取り込みファイル（JSON）を選ぶと、内容を確認してから追加だけ行います。今あるタスクは消えたり置き換わったりしません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle("Cookieを含める", isOn: $store.includeCookies)
            if store.includeCookies {
                Text("サイトにログインした状態（Cookie）がバックアップファイルに入ります。ファイルが漏れると、ログインを乗っ取られる危険があります。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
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
            NavigationLink {
                CleanupView()
                    .onDisappear { onCleanupFinished() }
            } label: {
                HStack {
                    Label("お掃除確認", systemImage: "trash")
                    Spacer()
                    Text(cleanupSummaryText)
                        .foregroundStyle(.secondary)
                }
            }
            .onAppear { cleanupSummary = OrphanCleanup.summary() }
            .onChange(of: store.isRunning) { _, isRunning in
                // A backup (and its automatic cleanup) just
                // finished on this screen; show the new count.
                // The backup ran on fresh stores, so it may
                // also have generated occurrences or cleaned
                // up in the database behind the live stores:
                // let the caller reload them either way.
                if !isRunning {
                    cleanupSummary = OrphanCleanup.summary()
                    onCleanupFinished()
                }
            }
            Toggle("バックアップ後に自動お掃除",
                   isOn: $store.cleanupAfterBackup)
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

// MARK: - Background Shortcut guide (settings)

/// How to set up the background Shortcut actions in the Shortcuts
/// app. Shown in settings → データ, tap to open; the same text is
/// in the README manual.
struct BackgroundShortcutGuideSection: View {
    @State private var isExpanded = false

    var body: some View {
        Section {
            DisclosureGroup("裏で動くショートカットの作り方",
                            isExpanded: $isExpanded) {
                Text("ショートカットアプリの「オートメーション」で、時刻を指定してこのアプリのアクションを実行する形にします。オートメーションは「すぐに実行」にし、実行通知はオフにすると静かです。複数を続けて実行するときは、日替わり処理→サイト全更新→ホーム画面更新→バックアップの順にしてください。サイト全更新で最新を取ってから、ホーム画面更新で表示を合わせるためです。")
                guideRow(
                    "日替わり処理（裏）",
                    "アプリの日の区切り時刻の少しあとに実行します。ウィジェット／Watchで押した操作の反映、期限切れの終了、昨日の記録、今日のタスク作成、天気タスクの確認、通知予約の作り直しをします。通知設定で「日替わり処理で昨日分の通知を消す」がオンのときは、昨日までの未完了通知・リマインダー・ポモドーロ終了通知も消します。")
                guideRow(
                    "サイトを全更新する（裏）",
                    "サイトを最新確認します。通信を使うため、Wi-Fiのときだけ実行するのがおすすめです。終わった分だけ保存されるので、何回か呼ぶと続きから進みます。")
                guideRow(
                    "ホーム画面を更新する（裏）",
                    "バッジ、ウィジェット、通知、Live Activity、Apple Watchを最新の状態にします。サイト全更新のあとに続けて実行すると、朝の表示がそろいます。")
                guideRow(
                    "バックアップする（裏）",
                    "設定→データのバックアップで、保存先フォルダを先に選んでください。選んだ曜日だけ実行されます。")
                guideRow(
                    "ポモドーロを開始する（裏）／終了する（裏）",
                    "アプリを開かずにポモドーロを開始・終了します。集中時間はアプリの設定に従います。")
                Text("どのアクションも、アプリを開かずに裏で動きます。ポイントの精算とヘルスケア歩数の判定は、アプリを開いたときに行います。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func guideRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Day rollover (日替わり処理（裏）)

/// The day-rollover order agreed with the user: apply pending
/// widget / Watch actions, expire overdue tasks (stopping the
/// Pomodoro timer), save yesterday's record, create today's
/// recurring tasks, check the weather task, clear yesterday's
/// delivered notifications when that setting is on, then rebuild
/// notification reservations (reminder conditions included).
/// Points and health steps stay foreground-only; the
/// share-sheet inbox is imported here too. Badge, widget,
/// Watch and Live Activity updates stay with the home screen
/// update.
@MainActor
enum BackgroundDayRollover {
    static func run() async {
        let linkStore = LinkStore()
        let taskStore = TaskStore(generateOnInit: false)
        // 1. Reflect widget / Watch taps first, so a task done
        //    there is not treated as expired below. With Face ID
        //    lock on this stays queued until unlock, as in the
        //    foreground.
        ShareSiteImporter.importInboxInBackground(linkStore: linkStore)
        BackgroundPendingActions.apply(linkStore: linkStore,
                                       taskStore: taskStore)
        // 2. Expire overdue tasks; a started one that expired
        //    stops the Pomodoro timer right away.
        if taskStore.expireOverdueTasks() {
            PomodoroStore.perform(action: "end")
        }
        // 3. Finalise yesterday's record before today's tasks are
        //    created.
        BackgroundDayRecordSaver.saveYesterday(linkStore: linkStore,
                                               taskStore: taskStore)
        // 4. Create today's recurring tasks.
        if taskStore.generateOccurrences() {
            PomodoroStore.perform(action: "end")
        }
        // 5. Weather task check (once per day). A failed location
        //    or forecast fetch does not mark the day checked, so
        //    opening the app retries it.
        let weather = WeatherTaskStore()
        _ = await weather.check(
            boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes),
            fromBackgroundShortcut: true
        ) { kind, logicalDay, memo, title in
            WeatherTaskCreator.create(
                kind: kind, logicalDay: logicalDay, memo: memo,
                title: title, linkStore: linkStore,
                taskStore: taskStore, weather: weather)
        }
        // 6. When the setting is on, remove delivered
        //    notifications from before the current logical day.
        //    Today's delivered notifications stay, so chains
        //    already notified today are not notified again.
        await DeliveredNotificationCleaner
            .clearYesterdayDeliveredNotifications(
                boundary: DayBoundary(
                    minutes: taskStore.dayBoundaryMinutes))
        // 7. Rebuild notification reservations for the new day,
        // judging reminder conditions on the state just made.
        await BackgroundNotificationUpdater.rebuild(
            linkStore: linkStore, taskStore: taskStore)
    }
}
