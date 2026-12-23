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
    /// Includes the first notification. Nil means no count limit.
    var maxCount: Int?
    /// End time for same-day rules, stored as minutes after midnight.
    var endTimeMinutes: Int?
    /// End date/time for until-stopped-or-completed rules.
    var endDate: Date?
    var stopMode: RemainingNotificationStopMode = .sameDay

    var targetLabel: String { tag ?? "全体" }
    var timeText: String { String(format: "%d:%02d", hour, minute) }
    var bodyText: String {
        if let tag {
            return "\(tag)の残りがあります"
        }
        return "今日の残りがあります"
    }

    var summaryText: String {
        var parts = [timeText, scope.label]
        if includeOptional { parts.append("任意サイト含む") }
        if let intervalMinutes {
            parts.append(intervalMinutes >= 60 && intervalMinutes % 60 == 0
                ? "\(intervalMinutes / 60)時間おき"
                : "\(intervalMinutes)分おき")
        } else {
            parts.append("繰り返しなし")
        }
        parts.append(stopMode == .sameDay ? "当日中" : "止めるまで")
        if let maxCount { parts.append("最大\(maxCount)回") }
        if stopMode == .sameDay, let endTimeMinutes {
            parts.append(String(format: "%d:%02dまで", endTimeMinutes / 60, endTimeMinutes % 60))
        }
        if stopMode == .untilStoppedOrCompleted, let endDate {
            parts.append(endDate.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + "まで")
        }
        return parts.joined(separator: "・")
    }
}

struct RemainingNotificationSettings: Codable, Equatable {
    var masterEnabled: Bool
    var snoozeMinutes: Int
    var rules: [RemainingNotificationRule]
    /// Same-day chains stopped from a notification, keyed by rule ID.
    /// The value is the chain-start time. A later day's chain is unaffected.
    var stoppedChains: [String: Double]
    /// Until-stopped rules stopped from a notification.
    var stoppedRuleIDs: [String]
    var didRequestFirstLaunchPermission: Bool

    static let storageKey = "pocketLink.remainingNotifications.v1"
    static let existedBeforeFeatureKey = "pocketLink.remainingNotifications.existedBeforeFeature"

    static func load() -> RemainingNotificationSettings? {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RemainingNotificationSettings.self, from: data) else {
            return nil
        }
        return decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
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
        defaults.set(oldKeys.contains { defaults.object(forKey: $0) != nil }, forKey: existedBeforeFeatureKey)
    }

    static var isFreshInstall: Bool {
        UserDefaults.standard.object(forKey: existedBeforeFeatureKey) as? Bool == false
    }

    static func initial() -> RemainingNotificationSettings {
        let fresh = isFreshInstall
        var rule = RemainingNotificationRule()
        rule.tag = nil
        rule.isEnabled = fresh
        rule.hour = 20
        rule.minute = 0
        rule.scope = .todayTarget
        rule.includeOptional = false
        rule.intervalMinutes = nil
        rule.stopMode = .sameDay

        // For an existing user, preserve the effective master state of the
        // notifications they already had. The new remaining rule itself
        // remains disabled until they choose to enable it.
        let existingNotificationsEnabled: Bool
        if fresh {
            existingNotificationsEnabled = true
        } else if UserDefaults.standard.bool(forKey: "pocketLink.signingReminder.enabled") {
            existingNotificationsEnabled = true
        } else if let data = UserDefaults.standard.data(forKey: "pocketLink.reminders.v1"),
                  let reminders = try? JSONDecoder().decode([ReminderItem].self, from: data) {
            existingNotificationsEnabled = reminders.contains(where: \.isEnabled)
        } else {
            existingNotificationsEnabled = false
        }

        return RemainingNotificationSettings(
            masterEnabled: existingNotificationsEnabled,
            snoozeMinutes: 30,
            rules: [rule],
            stoppedChains: [:],
            stoppedRuleIDs: [],
            didRequestFirstLaunchPermission: false
        )
    }
}

struct RemainingNotificationContext {
    var items: [LinkItem]
    var badgeWeekdaysByTag: [String: Set<Int>]
}

@MainActor
final class RemainingNotificationStore: ObservableObject {
    @Published private(set) var settings: RemainingNotificationSettings {
        didSet { settings.save() }
    }
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var alertSetting: UNNotificationSetting = .notSupported
    @Published private(set) var soundSetting: UNNotificationSetting = .notSupported
    @Published private(set) var badgeSetting: UNNotificationSetting = .notSupported

    private var scheduleGeneration = 0

    init() {
        if let loaded = RemainingNotificationSettings.load() {
            settings = loaded
        } else {
            let initial = RemainingNotificationSettings.initial()
            settings = initial
            initial.save()
        }
        RemainingNotificationActionHandler.registerCategories()
        Task { await refreshAuthorization() }
    }

    var masterEnabled: Bool { settings.masterEnabled }
    var rules: [RemainingNotificationRule] { settings.rules }
    var snoozeMinutes: Int { settings.snoozeMinutes }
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
    }

    func setMasterEnabled(_ enabled: Bool) {
        settings.masterEnabled = enabled
    }

    func setSnoozeMinutes(_ minutes: Int) {
        settings.snoozeMinutes = minutes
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
        updated.stoppedChains.removeValue(forKey: rule.id.uuidString)
        updated.stoppedRuleIDs.removeAll { $0 == rule.id.uuidString }
        settings = updated
    }

    func deleteRule(_ rule: RemainingNotificationRule) {
        var updated = settings
        updated.rules.removeAll { $0.id == rule.id }
        updated.stoppedChains.removeValue(forKey: rule.id.uuidString)
        updated.stoppedRuleIDs.removeAll { $0 == rule.id.uuidString }
        settings = updated
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
                $0.hasPrefix("remaining.\(rule.id.uuidString).") || $0 == "remaining.snooze.\(rule.id.uuidString)"
            })
        }
    }

    func setRuleEnabled(_ rule: RemainingNotificationRule, enabled: Bool) {
        var updated = settings
        guard let index = updated.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        updated.rules[index].isEnabled = enabled
        if enabled {
            updated.stoppedChains.removeValue(forKey: rule.id.uuidString)
            updated.stoppedRuleIDs.removeAll { $0 == rule.id.uuidString }
        }
        settings = updated
    }

    func renameTag(_ old: String, to new: String) {
        guard old != new else { return }
        var updated = settings
        var changed = false
        for index in updated.rules.indices where updated.rules[index].tag == old {
            updated.rules[index].tag = new
            changed = true
        }
        if changed { settings = updated }
    }

    func deleteTag(_ tag: String) {
        var updated = settings
        let removed = updated.rules.filter { $0.tag == tag }
        guard !removed.isEmpty else { return }
        updated.rules.removeAll { $0.tag == tag }
        for rule in removed {
            updated.stoppedChains.removeValue(forKey: rule.id.uuidString)
            updated.stoppedRuleIDs.removeAll { $0 == rule.id.uuidString }
        }
        settings = updated
    }

    func refreshAuthorization() async {
        let current = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = current.authorizationStatus
        alertSetting = current.alertSetting
        soundSetting = current.soundSetting
        badgeSetting = current.badgeSetting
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

    /// Schedules remaining notifications within `budget` pending requests.
    /// The first occurrence of every enabled rule is reserved before the
    /// remaining capacity is filled chronologically, so one short-interval
    /// rule cannot starve every other rule of its first notification.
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
        let remainingPending = pending.filter { $0.identifier.hasPrefix("remaining.") }

        let canNotify = settings.masterEnabled
            && (authorizationStatus == .authorized || authorizationStatus == .provisional || authorizationStatus == .ephemeral)
        guard canNotify, budget > 0 else {
            center.removePendingNotificationRequests(withIdentifiers: remainingPending.map(\.identifier))
            return 0
        }

        let now = Date()
        let currentEligibleRuleIDs = Set(settings.rules.filter {
            $0.isEnabled && !isStopped($0, chainStart: nil) && hasCurrentRemaining(rule: $0, context: context, now: now)
        }.map { $0.id.uuidString })
        let preservedSnoozes = remainingPending.filter { request in
            guard request.identifier.hasPrefix("remaining.snooze.") else { return false }
            let ruleID = String(request.identifier.dropFirst("remaining.snooze.".count))
            return currentEligibleRuleIDs.contains(ruleID)
        }
        let preservedIDs = Set(preservedSnoozes.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: remainingPending.map(\.identifier).filter { !preservedIDs.contains($0) })

        let regularBudget = max(0, budget - preservedSnoozes.count)
        guard regularBudget > 0 else { return preservedSnoozes.count }

        let candidatesByRule = settings.rules
            .filter { $0.isEnabled && !settings.stoppedRuleIDs.contains($0.id.uuidString) }
            .map { candidates(for: $0, context: context, now: now, limit: regularBudget) }
            .filter { !$0.isEmpty }
        let selected = allocate(candidatesByRule: candidatesByRule, budget: regularBudget)

        var scheduled = preservedSnoozes.count
        for candidate in selected {
            guard generation == scheduleGeneration, !Task.isCancelled else { return scheduled }
            let content = UNMutableNotificationContent()
            content.title = "毎日ちょっとずつ"
            content.body = candidate.rule.bodyText
            content.sound = .default
            content.categoryIdentifier = candidate.rule.intervalMinutes == nil
                ? RemainingNotificationActionHandler.onceCategoryID
                : RemainingNotificationActionHandler.repeatCategoryID
            content.userInfo = [
                "kind": "remaining",
                "ruleID": candidate.rule.id.uuidString,
                "tag": candidate.rule.tag ?? "すべて",
                "chainStart": String(candidate.chainStart.timeIntervalSince1970),
                "stopMode": candidate.rule.stopMode.rawValue
            ]
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: candidate.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier = "remaining.\(candidate.rule.id.uuidString).\(Int(candidate.chainStart.timeIntervalSince1970)).\(Int(candidate.date.timeIntervalSince1970))"
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                scheduled += 1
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
    }

    private func allocate(candidatesByRule: [[Candidate]], budget: Int) -> [Candidate] {
        var selected: [Candidate] = []
        var selectedKeys = Set<String>()

        func key(_ candidate: Candidate) -> String {
            "\(candidate.rule.id.uuidString)|\(candidate.chainStart.timeIntervalSince1970)|\(candidate.date.timeIntervalSince1970)"
        }

        // Reserve each rule's first occurrence first.
        for candidates in candidatesByRule.sorted(by: { ($0.first?.date ?? .distantFuture) < ($1.first?.date ?? .distantFuture) }) {
            guard selected.count < budget, let first = candidates.first else { break }
            selected.append(first)
            selectedKeys.insert(key(first))
        }
        let rest = candidatesByRule.flatMap { $0 }
            .filter { !selectedKeys.contains(key($0)) }
            .sorted { $0.date < $1.date }
        for candidate in rest where selected.count < budget {
            selected.append(candidate)
        }
        return selected.sorted { $0.date < $1.date }
    }

    private func candidates(for rule: RemainingNotificationRule, context: RemainingNotificationContext, now: Date, limit: Int) -> [Candidate] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var starts: [Date] = []
        // Yesterday is included so an until-stopped chain that crossed
        // midnight can continue. The horizon is bounded because future
        // remaining state is necessarily an assumption; reservations are
        // replenished whenever the app observes a state change.
        for offset in -1...400 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let start = calendar.date(bySettingHour: rule.hour, minute: rule.minute, second: 0, of: day),
                  isBadgeTargetDate(start, rule: rule, context: context) else { continue }
            starts.append(start)
        }

        var result: [Candidate] = []
        var remainingByWeekdayAndFuture: [String: Bool] = [:]
        for (index, chainStart) in starts.enumerated() {
            if result.count >= limit { break }
            let nextStart = index + 1 < starts.count ? starts[index + 1] : nil
            if rule.stopMode == .sameDay, calendar.startOfDay(for: chainStart) < today {
                continue
            }
            if rule.stopMode == .untilStoppedOrCompleted, let nextStart, nextStart <= now {
                // This chain has already been superseded by the next start.
                continue
            }
            if isStopped(rule, chainStart: chainStart) { continue }
            let isFutureChain = calendar.startOfDay(for: chainStart) > today
            let remainingKey = "\(calendar.component(.weekday, from: chainStart))|\(isFutureChain)"
            let chainHasRemaining: Bool
            if let cached = remainingByWeekdayAndFuture[remainingKey] {
                chainHasRemaining = cached
            } else {
                chainHasRemaining = hasRemaining(rule: rule, chainStart: chainStart, context: context, now: now)
                remainingByWeekdayAndFuture[remainingKey] = chainHasRemaining
            }
            guard chainHasRemaining else { continue }

            var boundary: Date
            switch rule.stopMode {
            case .sameDay:
                let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: chainStart))?.addingTimeInterval(-1) ?? chainStart
                if let endTimeMinutes = rule.endTimeMinutes,
                   let end = calendar.date(bySettingHour: endTimeMinutes / 60, minute: endTimeMinutes % 60, second: 0, of: chainStart) {
                    boundary = min(endOfDay, end)
                } else {
                    boundary = endOfDay
                }
            case .untilStoppedOrCompleted:
                boundary = rule.endDate ?? .distantFuture
            }
            if let nextStart {
                // At the next start, the old chain is discarded and the new
                // chain begins. An occurrence exactly at that time belongs
                // to the new chain only.
                boundary = min(boundary, nextStart.addingTimeInterval(-1))
            }

            let maxCount = rule.maxCount ?? Int.max
            guard maxCount > 0 else { continue }
            if let intervalMinutes = rule.intervalMinutes {
                let interval = TimeInterval(max(5, min(1440, intervalMinutes)) * 60)
                var date = chainStart
                var count = 0
                while date <= boundary, count < maxCount, result.count < limit {
                    if date > now.addingTimeInterval(1) {
                        result.append(Candidate(rule: rule, chainStart: chainStart, date: date))
                    }
                    count += 1
                    date = date.addingTimeInterval(interval)
                }
            } else if chainStart > now.addingTimeInterval(1), chainStart <= boundary {
                result.append(Candidate(rule: rule, chainStart: chainStart, date: chainStart))
            }
        }
        return result.sorted { $0.date < $1.date }
    }

    private func isStopped(_ rule: RemainingNotificationRule, chainStart: Date?) -> Bool {
        if settings.stoppedRuleIDs.contains(rule.id.uuidString) { return true }
        guard let chainStart,
              let stopped = settings.stoppedChains[rule.id.uuidString] else { return false }
        return abs(stopped - chainStart.timeIntervalSince1970) < 1
    }

    private func isBadgeTargetDate(_ date: Date, rule: RemainingNotificationRule, context: RemainingNotificationContext) -> Bool {
        let weekday = Calendar.current.component(.weekday, from: date)
        if let tag = rule.tag {
            return context.badgeWeekdaysByTag[tag]?.contains(weekday) == true
        }
        return context.badgeWeekdaysByTag.values.contains { $0.contains(weekday) }
    }

    private func scopedItems(rule: RemainingNotificationRule, date: Date, context: RemainingNotificationContext) -> [LinkItem] {
        let weekday = Calendar.current.component(.weekday, from: date)
        let badgeTags = Set(context.badgeWeekdaysByTag.filter { $0.value.contains(weekday) }.keys)
        return context.items.filter { item in
            guard item.isArchived != true else { return false }
            if !rule.includeOptional, item.isOptionalSite { return false }
            if let tag = rule.tag {
                if tag == "なし" {
                    guard item.tagNames.isEmpty else { return false }
                } else {
                    guard item.tagNames.contains(tag) else { return false }
                }
            }
            if rule.scope == .todayTarget {
                let inScope = badgeTags.contains("すべて")
                    || (badgeTags.contains("なし") && item.tagNames.isEmpty)
                    || !badgeTags.isDisjoint(with: Set(item.tagNames))
                guard inScope else { return false }
            }
            return true
        }
    }

    private func hasRemaining(rule: RemainingNotificationRule, chainStart: Date, context: RemainingNotificationContext, now: Date) -> Bool {
        let items = scopedItems(rule: rule, date: chainStart, context: context)
        if Calendar.current.startOfDay(for: chainStart) > Calendar.current.startOfDay(for: now) {
            // Done/skipped state resets on a future day. Reserve on the
            // assumption that scoped items will remain then; opening the
            // app or changing state replenishes/cancels reservations.
            return !items.isEmpty
        }
        return items.contains { !$0.isDoneToday && !$0.isSkippedToday }
    }

    private func hasCurrentRemaining(rule: RemainingNotificationRule, context: RemainingNotificationContext, now: Date) -> Bool {
        scopedItems(rule: rule, date: now, context: context)
            .contains { !$0.isDoneToday && !$0.isSkippedToday }
    }
}

enum RemainingNotificationActionHandler {
    static let repeatCategoryID = "remaining.repeat"
    static let onceCategoryID = "remaining.once"
    static let stopActionID = "remaining.stop"
    static let snoozeActionID = "remaining.snooze"

    static func registerCategories() {
        let stop = UNNotificationAction(identifier: stopActionID, title: "この通知を止める", options: [])
        let snooze = UNNotificationAction(identifier: snoozeActionID, title: "あとで知らせる", options: [])
        let repeatCategory = UNNotificationCategory(
            identifier: repeatCategoryID,
            actions: [stop],
            intentIdentifiers: [],
            options: []
        )
        let onceCategory = UNNotificationCategory(
            identifier: onceCategoryID,
            actions: [stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        // Defining the actions on iPhone also makes them available when
        // the notification is presented on Apple Watch.
        UNUserNotificationCenter.current().setNotificationCategories([repeatCategory, onceCategory])
    }

    static func handleStop(userInfo: [AnyHashable: Any]) {
        guard let ruleID = userInfo["ruleID"] as? String,
              var settings = RemainingNotificationSettings.load() else { return }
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
        settings.save()

        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
                $0.hasPrefix("remaining.\(ruleID).") || $0 == "remaining.snooze.\(ruleID)"
            })
            await MainActor.run {
                NotificationCenter.default.post(name: Notification.Name("pocketLink.notificationsChanged"), object: nil)
            }
        }
    }

    static func handleSnooze(content: UNNotificationContent, userInfo: [AnyHashable: Any]) async {
        guard let ruleID = userInfo["ruleID"] as? String,
              let settings = RemainingNotificationSettings.load(),
              settings.masterEnabled else { return }
        let snoozed = UNMutableNotificationContent()
        snoozed.title = content.title
        snoozed.body = content.body
        snoozed.sound = .default
        snoozed.categoryIdentifier = onceCategoryID
        snoozed.userInfo = userInfo
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(max(1, settings.snoozeMinutes) * 60),
            repeats: false
        )
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "remaining.snooze.\(ruleID)", content: snoozed, trigger: trigger)
        )
        await MainActor.run {
            NotificationCenter.default.post(name: Notification.Name("pocketLink.notificationsChanged"), object: nil)
        }
    }
}

struct RemainingNotificationRuleRow: View {
    let rule: RemainingNotificationRule
    let onEdit: () -> Void
    let onEnabledChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.targetLabel)
                        .foregroundStyle(.primary)
                    Text(rule.summaryText)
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
    let onSave: (RemainingNotificationRule) -> Void
    let onDelete: (() -> Void)?

    @State private var isEnabled: Bool
    @State private var target: String
    @State private var startTime: Date
    @State private var scope: RemainingNotificationScope
    @State private var includeOptional: Bool
    @State private var repeats: Bool
    @State private var intervalPreset: Int
    @State private var customIntervalText: String
    @State private var stopMode: RemainingNotificationStopMode
    @State private var hasMaxCount: Bool
    @State private var maxCountText: String
    @State private var hasEnd: Bool
    @State private var endTime: Date
    @State private var endDate: Date
    @State private var errorMessage: String?

    init(
        rule: RemainingNotificationRule?,
        categories: [String],
        onSave: @escaping (RemainingNotificationRule) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        original = rule
        self.categories = categories
        self.onSave = onSave
        self.onDelete = onDelete

        let calendar = Calendar.current
        let now = Date()
        _isEnabled = State(initialValue: rule?.isEnabled ?? true)
        _target = State(initialValue: rule?.tag ?? "__overall__")
        _startTime = State(initialValue: calendar.date(bySettingHour: rule?.hour ?? 20, minute: rule?.minute ?? 0, second: 0, of: now) ?? now)
        _scope = State(initialValue: rule?.scope ?? .todayTarget)
        _includeOptional = State(initialValue: rule?.includeOptional ?? false)
        _repeats = State(initialValue: rule?.intervalMinutes != nil)
        let interval = rule?.intervalMinutes ?? 30
        _intervalPreset = State(initialValue: [15, 30, 60, 120].contains(interval) ? interval : 0)
        _customIntervalText = State(initialValue: String(interval))
        _stopMode = State(initialValue: rule?.stopMode ?? .sameDay)
        _hasMaxCount = State(initialValue: rule?.maxCount != nil)
        _maxCountText = State(initialValue: String(rule?.maxCount ?? 3))
        _hasEnd = State(initialValue: rule?.endTimeMinutes != nil || rule?.endDate != nil)
        let endMinutes = rule?.endTimeMinutes ?? 22 * 60
        _endTime = State(initialValue: calendar.date(bySettingHour: endMinutes / 60, minute: endMinutes % 60, second: 0, of: now) ?? now)
        _endDate = State(initialValue: rule?.endDate ?? calendar.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("通知する", isOn: $isEnabled)
                    Picker("対象", selection: $target) {
                        Text("全体").tag("__overall__")
                        ForEach(categories, id: \.self) { tag in
                            Text(tag).tag(tag)
                        }
                        Text("なし").tag("なし")
                    }
                    .tint(.primary)
                    DatePicker("開始時刻", selection: $startTime, displayedComponents: .hourAndMinute)
                    Picker("残りの範囲", selection: $scope) {
                        ForEach(RemainingNotificationScope.allCases) { value in
                            Text(value.label).tag(value)
                        }
                    }
                    .tint(.primary)
                    Toggle("任意サイトを含める", isOn: $includeOptional)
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
                            HStack {
                                Text("間隔")
                                Spacer()
                                TextField("分", text: $customIntervalText)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 80)
                                Text("分")
                                    .foregroundStyle(.secondary)
                            }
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
            .navigationTitle(original == nil ? "残り通知を追加" : "残り通知を編集")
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
            interval = intervalPreset == 0 ? Int(customIntervalText.trimmingCharacters(in: .whitespacesAndNewlines)) : intervalPreset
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
                guard let endTimeMinutes, endTimeMinutes > startMinutes else {
                    errorMessage = "終了時刻は開始時刻より後にしてください。"
                    return
                }
            case .untilStoppedOrCompleted:
                guard endDate > Date() else {
                    errorMessage = "終了日時は未来の日時を指定してください。"
                    return
                }
                savedEndDate = endDate
            }
        }

        var rule = original ?? RemainingNotificationRule()
        rule.tag = target == "__overall__" ? nil : target
        rule.isEnabled = isEnabled
        rule.hour = startParts.hour ?? 20
        rule.minute = startParts.minute ?? 0
        rule.scope = scope
        rule.includeOptional = includeOptional
        rule.intervalMinutes = interval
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
