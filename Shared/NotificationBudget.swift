import Foundation
#if os(iOS)
import UserNotifications

/// iOS keeps at most 64 pending notification requests per app.
/// Every place that adds one goes through here first: when the
/// budget is full, the lowest-priority reservation (the farthest
/// ordinary remaining notification, never a snooze, the Pomodoro
/// phase end, a reminder, the signing notice or the backup
/// reminder) is dropped to make room. If nothing may be dropped,
/// the new request is not added.
enum NotificationBudget {
    static let limit = 64

    static func fireDate(of request: UNNotificationRequest) -> Date {
        if let trigger = request.trigger as? UNCalendarNotificationTrigger {
            return trigger.nextTriggerDate() ?? .distantFuture
        }
        if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            return Date().addingTimeInterval(trigger.timeInterval)
        }
        return .distantFuture
    }

    /// Ordinary remaining notifications are the only droppable
    /// kind; snoozes and everything else keep their place.
    static func isDroppable(_ request: UNNotificationRequest) -> Bool {
        request.identifier.hasPrefix("remaining.")
            && !request.identifier.hasPrefix("remaining.snooze.")
    }

    /// Drops farthest droppable requests until `count` slots are
    /// free (counting a request with the same identifier as
    /// already occupying its slot). Returns whether room exists.
    @discardableResult
    static func makeRoom(for identifier: String? = nil,
                         count: Int = 1) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        var occupied = pending.count
        if let identifier,
           pending.contains(where: { $0.identifier == identifier }) {
            occupied -= 1
        }
        var excess = occupied + count - limit
        guard excess > 0 else { return true }
        // 事前通知 (phase "pre") are dropped before every
        // other droppable reservation, farthest first
        // within each kind, so a start-time notification
        // keeps its place ahead of its own 事前通知.
        func isPreNotification(
            _ request: UNNotificationRequest
        ) -> Bool {
            request.content.userInfo["phase"] as? String
                == "pre"
        }
        let droppable = pending
            .filter { isDroppable($0) && $0.identifier != identifier }
            .sorted {
                if isPreNotification($0) != isPreNotification($1) {
                    return isPreNotification($0)
                }
                return fireDate(of: $0) > fireDate(of: $1)
            }
        var drop: [String] = []
        for request in droppable where excess > 0 {
            drop.append(request.identifier)
            excess -= 1
        }
        if !drop.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: drop)
        }
        return excess <= 0
    }

    /// Adds a request within the 64 budget, dropping the
    /// lowest-priority reservations first when needed.
    @discardableResult
    static func add(_ request: UNNotificationRequest) async -> Bool {
        guard await makeRoom(for: request.identifier) else { return false }
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }
}
#endif
