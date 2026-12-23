import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        RemainingNotificationSettings.prepareExistingUserFlag()
        RemainingNotificationActionHandler.registerCategories()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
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
        if let linkID = response.notification.request.content.userInfo["linkID"] as? String, !linkID.isEmpty {
            UserDefaults.standard.set(linkID, forKey: "pocketLink.pendingOpenLinkID")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPendingLink"), object: nil)
            return
        }
        if let name = response.notification.request.content.userInfo["shortcutName"] as? String,
           !name.isEmpty,
           let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") {
            await UIApplication.shared.open(url)
            return
        }
        UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenSettings")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.openSettings"), object: nil)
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
            ContentView()
                .preferredColorScheme(appearanceColorScheme)
        }
    }
}
