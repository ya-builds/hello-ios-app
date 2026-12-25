import Foundation
import UserNotifications

/// Mirror of the data needed to rebuild badge/notifications, kept
/// in the App Group shared area so the widget extension can see
/// the same state as the app. The originals stay in the app's
/// standard defaults untouched; this is a copy, refreshed whenever
/// the app refreshes notifications (foreground, background home
/// update, restore/reset through the same refresh path). Old
/// backups restore into the standard defaults as before and are
/// mirrored on the next refresh.
enum SharedDataMirror {
    /// Standard-defaults keys copied into the shared suite:
    /// sites, categories/tags, tasks, notification rules and
    /// reminders, badge targeting and the day boundary.
    static let mirroredKeys = [
        "pocketLink.items.v1",
        "pocketLink.categories.v1",
        "pocketLink.tagDisplayOrder",
        "pocketLink.taskFeature.v1",
        "pocketLink.dayBoundaryMinutes",
        "pocketLink.badgeCountMode",
        "pocketLink.badgeTarget",
        "pocketLink.badgeTargetsByWeekday",
        "pocketLink.badgeWeekdaysByTag",
        "pocketLink.badgeDaySelectionsByTag",
        "pocketLink.reminders.v1",
        "pocketLink.signingReminder.enabled",
        "pocketLink.signingReminder.hour",
        "pocketLink.signingReminder.minute",
        "pocketLink.signingReminder.manualExpiry",
        "pocketLink.signingReminder.shortcutName",
        "pocketLink.backupReminder.enabled",
        "pocketLink.backupReminder.days",
        "pocketLink.backupReminder.hour",
        "pocketLink.backupReminder.minute",
        "pocketLink.backupReminder.enabledAt"
    ]

    /// Notification-rule settings live under their own key in
    /// NotificationFeature; mirror it too when present.
    static let notificationSettingsKey = "pocketLink.remainingNotifications.v1"

    static func mirrorFromStandardDefaults() {
        guard let shared = PhoneWidgetAppGroup.defaults else { return }
        let standard = UserDefaults.standard
        for key in mirroredKeys + [notificationSettingsKey] {
            if let value = standard.object(forKey: key) {
                shared.set(value, forKey: "mirror." + key)
            } else {
                shared.removeObject(forKey: "mirror." + key)
            }
        }
        shared.synchronize()
    }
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

    /// After a widget done/skip: drop the entry from the badge if
    /// it was counted, and remove its pending/delivered
    /// notifications. Undo reverses the badge part.
    static func reconcile(entryID: String, action: String) async {
        if action == "done" || action == "skip" || action == "pause" {
            await removeNotifications(entryID: entryID)
        }
        guard action == "done" || action == "skip"
                || action == "undoDone" || action == "undoSkip",
              let shared = PhoneWidgetAppGroup.defaults,
              shared.object(forKey: badgeCountKey) != nil else { return }
        var entryIDs = shared.stringArray(forKey: badgeEntryIDsKey) ?? []
        var count = shared.integer(forKey: badgeCountKey)
        if action == "done" || action == "skip" {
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
