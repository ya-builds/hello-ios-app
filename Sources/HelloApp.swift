import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let linkID = response.notification.request.content.userInfo["linkID"] as? String, !linkID.isEmpty {
            UserDefaults.standard.set(linkID, forKey: "pocketLink.pendingOpenLinkID")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPendingLink"), object: nil)
            return
        }
        guard let name = response.notification.request.content.userInfo["shortcutName"] as? String,
              !name.isEmpty,
              let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") else { return }
        await UIApplication.shared.open(url)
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
