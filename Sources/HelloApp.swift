import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        RemainingNotificationSettings.prepareExistingUserFlag()
        WatchSyncManager.shared.activate()
        RemainingNotificationActionHandler.registerCategories()
        UNUserNotificationCenter.current().delegate = self
        application.shortcutItems = [
            UIApplicationShortcutItem(type: "todayRemaining", localizedTitle: "今日の残り", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "pawprint.fill")),
            UIApplicationShortcutItem(type: "addTask", localizedTitle: "タスクを追加", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "checklist")),
            UIApplicationShortcutItem(type: "addSite", localizedTitle: "サイトを追加", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "link")),
            UIApplicationShortcutItem(type: "refreshAll", localizedTitle: "全更新", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "arrow.clockwise"))
        ]
        if let shortcutItem = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            handleShortcut(shortcutItem)
            return false
        }
        return true
    }

    func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        handleShortcut(shortcutItem)
        completionHandler(true)
    }

    private func handleShortcut(_ shortcutItem: UIApplicationShortcutItem) {
        let defaults = UserDefaults.standard
        defaults.set(shortcutItem.type, forKey: "pocketLink.pendingIntentAction")
        defaults.set("", forKey: "pocketLink.pendingIntentValue")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.pendingIntentAction"), object: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // Notification taps/actions reattach any Live Activity that
        // iOS dismissed while the app was away.
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        await StartedEntryLiveActivityActionHandler.syncCurrentStoredAndWait()
        let userInfo = response.notification.request.content.userInfo
        if userInfo["kind"] as? String == "pomodoro" {
            UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenPomodoro")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPomodoro"), object: nil)
            return
        }
        if userInfo["kind"] as? String == "aggregate" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set("すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "siteTiming" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.startActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "start")
            case RemainingNotificationActionHandler.completeActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "complete")
            case RemainingNotificationActionHandler.skipActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "skip")
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "task" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.startActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "start")
            case RemainingNotificationActionHandler.pauseActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "pause")
            case RemainingNotificationActionHandler.completeActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "complete")
            case RemainingNotificationActionHandler.skipActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "skip")
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "remaining" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "backup" {
            // Open settings on the data tab, where export lives.
            UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenSettings")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openSettings"), object: nil)
            return
        }
        if let linkID = response.notification.request.content.userInfo["linkID"] as? String, !linkID.isEmpty {
            UserDefaults.standard.set(linkID, forKey: "pocketLink.pendingOpenLinkID")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPendingLink"), object: nil)
            return
        }
        if let name = response.notification.request.content.userInfo["shortcutName"] as? String,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            TaskShortcutLauncher.run(name)
            return
        }
        UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenSettings")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.openSettings"), object: nil)
    }

    /// Applies a task notification's 完了 / 今日はやらない action, then asks
    /// the app to reschedule notifications.
    private func handleTaskNotificationAction(userInfo: [AnyHashable: Any], action: String) async {
        if let occurrenceIDText = userInfo["occurrenceID"] as? String,
           let occurrenceID = UUID(uuidString: occurrenceIDText) {
            var applied = TaskStore.applyNotificationAction(occurrenceID: occurrenceID, action: action)
            if !applied,
               let definitionIDText = userInfo["definitionID"] as? String,
               let definitionID = UUID(uuidString: definitionIDText),
               let scheduledDayText = userInfo["scheduledDay"] as? String,
               let scheduledDayEpoch = Double(scheduledDayText) {
                // The reservation was made before this occurrence existed,
                // so its ID is a placeholder. Generating due occurrences
                // and resolving by definition + scheduled day finds the
                // real occurrence to complete or skip.
                let scheduledDay = Calendar.current.startOfDay(
                    for: Date(timeIntervalSince1970: scheduledDayEpoch)
                )
                let resolvedID = await MainActor.run { () -> UUID? in
                    let store = TaskStore()
                    return store.occurrences.first {
                        $0.definitionID == definitionID
                            && !$0.manuallyCreated
                            && Calendar.current.startOfDay(for: $0.scheduledDay) == scheduledDay
                            && $0.status == .pending
                    }?.id
                }
                if let resolvedID {
                    applied = TaskStore.applyNotificationAction(occurrenceID: resolvedID, action: action)
                }
            }
            _ = applied
        }
        if action != "start" {
            RemainingNotificationActionHandler.removePendingTaskNotifications(userInfo: userInfo)
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: Notification.Name("pocketLink.notificationsChanged"),
                object: nil
            )
            StartedEntryLiveActivityActionHandler.syncCurrentStored()
        }
        await BackgroundHomeUpdater.runIfAppNotActive()
    }

    private func handleSiteTimingNotificationAction(userInfo: [AnyHashable: Any], action: String) {
        if let entryID = userInfo["entryID"] as? String,
           entryID.hasPrefix("site-"),
           let itemID = UUID(uuidString: String(entryID.dropFirst(5))) {
            _ = LinkStore.applyTimingNotificationAction(itemID: itemID, action: action)
        }
        if action != "start" {
            RemainingNotificationActionHandler.removePendingTimingNotifications(userInfo: userInfo)
        }
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
        Task { @MainActor in
            StartedEntryLiveActivityActionHandler.syncCurrentStored()
            await BackgroundHomeUpdater.runIfAppNotActive()
        }
    }
}

@main
struct HelloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("pocketLink.appearanceMode") private var appearanceModeRaw = "system"

    private var appearanceColorScheme: ColorScheme? {
        switch appearanceModeRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            StartupGateView()
                .preferredColorScheme(appearanceColorScheme)
        }
    }
}

/// Runs the read-only startup check before ContentView (and its
/// stores) exist, so nothing is seeded, saved, pruned or rebuilt
/// before the user has seen a contradiction.
private struct StartupGateView: View {
    @State private var evaluation = StartupGuard.evaluateDetailed()
    @State private var proceeded = false

    var body: some View {
        if proceeded || evaluation.decision == .normal {
            ContentView()
                .onAppear {
                    if evaluation.decision == .normal {
                        StartupGuard.clearProtectedUnits()
                        _ = StartupGuard.createMarker()
                    }
                }
        } else {
            StartupGuardView(
                decision: evaluation.decision,
                onInitialData: {
                    insertInitialData()
                    StartupGuard.clearProtectedUnits()
                    _ = StartupGuard.createMarker()
                    proceeded = true
                },
                onUseAsIs: {
                    // Touch nothing that was not found: protect
                    // those units, keep using what was read.
                    StartupGuard.setProtectedUnits(
                        evaluation.protectedUnits)
                    if evaluation.decision == .firstLaunch {
                        _ = StartupGuard.createMarker()
                    }
                    proceeded = true
                },
                onRestore: {
                    StartupGuard.setProtectedUnits(
                        evaluation.protectedUnits)
                    UserDefaults.standard.set(
                        true, forKey: "pocketLink.pendingOpenSettings")
                    proceeded = true
                })
        }
    }

    /// Adds the initial sites/tags that are missing (matched by
    /// URL / tag name). Nothing else is deleted or replaced.
    private func insertInitialData() {
        let defaults = UserDefaults.standard
        var items: [LinkItem] = []
        if let data = defaults.data(forKey: "pocketLink.items.v1"),
           let decoded = try? JSONDecoder().decode(
               [LinkItem].self, from: data) {
            items = decoded
        }
        var categories = defaults.stringArray(
            forKey: "pocketLink.categories.v1") ?? []
        if categories.isEmpty {
            categories = ["勉強", "ゲーム", "ナレッジ"]
        }
        let existingURLs = Set(items.map(\.urlString))
        for item in LinkStore.defaults
        where !existingURLs.contains(item.urlString) {
            var copy = item
            copy.id = UUID()
            items.append(copy)
            for tag in copy.tagNames where !categories.contains(tag) {
                categories.append(tag)
            }
        }
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: "pocketLink.items.v1")
        }
        defaults.set(categories, forKey: "pocketLink.categories.v1")
        defaults.set(true, forKey: "pocketLink.seeded.v1")
    }
}
