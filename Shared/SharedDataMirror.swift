import Foundation
import UserNotifications

/// Names of the old unused shared copies. They are kept only so
/// migration can remove stale `mirror.*` values once; nothing
/// writes them any more. Widget / Watch display copies and
/// pending actions below are separate and remain in use.
enum SharedDataMirror {
    static let legacyMirroredKeys = [
        "pocketLink.items.v1",
        "pocketLink.categories.v1",
        "pocketLink.tagDisplayOrder",
        "pocketLink.taskFeature.v1",
        AppSettings.key(.dayBoundaryMinutes),
        AppSettings.key(.badgeCountMode),
        AppSettings.key(.badgeTarget),
        AppSettings.key(.badgeTargetsByWeekday),
        AppSettings.key(.badgeWeekdaysByTag),
        AppSettings.key(.badgeDaySelectionsByTag),
        "pocketLink.reminders.v1",
        AppSettings.key(.signingEnabled),
        AppSettings.key(.signingHour),
        AppSettings.key(.signingMinute),
        "pocketLink.signingReminder.manualExpiry",
        AppSettings.key(.signingShortcutName),
        AppSettings.key(.backupReminderEnabled),
        AppSettings.key(.backupReminderDays),
        AppSettings.key(.backupReminderHour),
        AppSettings.key(.backupReminderMinute),
        "pocketLink.backupReminder.enabledAt",
        "pocketLink.remainingNotifications.v1"
    ]
}

/// Immediate badge/notification reconciliation for actions taken
/// outside the app process (widget buttons). The full rebuild
/// still happens in the app; this keeps the badge and the acted
/// entry's own notifications from staying stale until then.
/// Aggregate remaining notifications are left in place (they also
/// cover other entries) and are rebuilt by the app.
enum SurfaceActionReconciler {
    private static let badgeCountKey = "phoneWidget.badgeCount.v1"
    private static let badgeEntryIDsKey = "phoneWidget.badgeEntryIDs.v1"

    /// Called by the app whenever it sets the badge, so the widget
    /// knows the current count and which entries it covers.
    static func recordBadge(count: Int, entryIDs: [String]) {
        guard let shared = PhoneWidgetAppGroup.defaults else { return }
        shared.set(count, forKey: badgeCountKey)
        shared.set(entryIDs, forKey: badgeEntryIDsKey)
        shared.synchronize()
    }

    /// After a widget done/skip/tomorrow: drop the entry from
    /// the badge if it was counted, and remove its
    /// pending/delivered notifications (tomorrow moves it out
    /// of today, so today's notifications go too; the app
    /// rebuilds tomorrow's when it applies the action). Undo
    /// reverses the badge part; notifications are rebuilt by
    /// the app, as with undoDone / undoSkip.
    static func reconcile(entryID: String, action: String) async {
        if action == "done" || action == "skip"
            || action == "pause" || action == "tomorrow" {
            await removeNotifications(entryID: entryID)
        }
        guard action == "done" || action == "skip"
                || action == "tomorrow"
                || action == "undoDone" || action == "undoSkip"
                || action == "undoTomorrow",
              let shared = PhoneWidgetAppGroup.defaults,
              shared.object(forKey: badgeCountKey) != nil else { return }
        var entryIDs = shared.stringArray(forKey: badgeEntryIDsKey) ?? []
        var count = shared.integer(forKey: badgeCountKey)
        if action == "done" || action == "skip"
            || action == "tomorrow" {
            guard entryIDs.contains(entryID) else { return }
            entryIDs.removeAll { $0 == entryID }
            count = max(0, count - 1)
        } else {
            guard !entryIDs.contains(entryID) else { return }
            entryIDs.append(entryID)
            count += 1
        }
        shared.set(count, forKey: badgeCountKey)
        shared.set(entryIDs, forKey: badgeEntryIDsKey)
        shared.synchronize()
        #if os(iOS)
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
        #endif
    }

    private static func removeNotifications(entryID: String) async {
        let center = UNUserNotificationCenter.current()
        let occurrenceID = entryID.hasPrefix("task-")
            ? String(entryID.dropFirst(5)) : nil
        func matches(_ request: UNNotificationRequest) -> Bool {
            let userInfo = request.content.userInfo
            if let value = userInfo["entryID"] as? String, value == entryID {
                return true
            }
            if let occurrenceID,
               let value = userInfo["occurrenceID"] as? String,
               value == occurrenceID {
                return true
            }
            return false
        }
        let pending = await center.pendingNotificationRequests()
        let pendingIDs = pending.filter(matches).map(\.identifier)
        if !pendingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: pendingIDs)
        }
        let delivered = await center.deliveredNotifications()
        let deliveredIDs = delivered.map(\.request).filter(matches).map(\.identifier)
        if !deliveredIDs.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: deliveredIDs)
        }
    }
}
