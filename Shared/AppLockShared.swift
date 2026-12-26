import Foundation
#if os(iOS)
import LocalAuthentication
#endif

/// How much the home / lock-screen widgets (and, following the same
/// setting, the Live Activities) show while Face ID lock is on.
enum AppLockWidgetDisplay: String, Codable, Equatable, CaseIterable {
    case show
    case countOnly
    case hide

    var label: String {
        switch self {
        case .show: return "そのまま表示"
        case .countOnly: return "件数だけ表示"
        case .hide: return "内容を隠す"
        }
    }
}

/// Whether notifications carry their usual text while Face ID lock
/// is on, or only a generic line.
enum AppLockNotificationDisplay: String, Codable, Equatable, CaseIterable {
    case show
    case hide

    var label: String {
        switch self {
        case .show: return "そのまま表示"
        case .hide: return "内容を隠す"
        }
    }
}

/// Face ID lock settings. The default (lock off) is exactly the
/// behaviour before this feature existed, so older data and older
/// backups need no migration.
struct AppLockConfig: Codable, Equatable {
    var enabled: Bool = false
    /// Minutes away from the app before it locks again:
    /// 0 = すぐ, 1, 5.
    var delayMinutes: Int = 0
    var widgetDisplay: AppLockWidgetDisplay = .show
    var notificationDisplay: AppLockNotificationDisplay = .show
    /// Hide entry titles on the Apple Watch while the lock is on.
    var watchHideTitles: Bool = false

    var normalized: AppLockConfig {
        AppLockConfig(
            enabled: enabled,
            delayMinutes: [0, 1, 5].contains(delayMinutes) ? delayMinutes : 0,
            widgetDisplay: widgetDisplay,
            notificationDisplay: notificationDisplay,
            watchHideTitles: watchHideTitles
        )
    }

    /// Effective widget / Live Activity display: with the lock off
    /// everything shows as before.
    var effectiveWidgetDisplay: AppLockWidgetDisplay {
        enabled ? widgetDisplay : .show
    }

    var hidesNotificationContent: Bool {
        enabled && notificationDisplay == .hide
    }

    var hidesWatchTitles: Bool {
        enabled && watchHideTitles
    }

    /// Widget done/skip/start actions are allowed only while the
    /// titles they act on are visible.
    var allowsWidgetActions: Bool {
        effectiveWidgetDisplay == .show
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension AppLockConfig {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only (the lock-off
    /// defaults), so one broken field does not lose the rest.
    /// The main app records the fallback through the shared
    /// tolerant helpers; the widget / Watch / share extension
    /// targets do not all include those helpers (the share
    /// extension compiles this file on its own), so they decode
    /// the same defaults by hand without recording.
    init(from decoder: Decoder) throws {
        enum CodingKeys: String, CodingKey {
            case enabled, delayMinutes, widgetDisplay
            case notificationDisplay, watchHideTitles
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        #if MAIN_APP
        _ = decoder.decodeIssues
        enabled = container.tolerant(
            Bool.self, forKey: .enabled,
            default: false, label: "Face IDロックの有効状態")
        delayMinutes = container.tolerant(
            Int.self, forKey: .delayMinutes,
            default: 0, label: "Face IDロックの再ロックまでの時間")
        widgetDisplay = container.tolerant(
            AppLockWidgetDisplay.self, forKey: .widgetDisplay,
            default: .show, label: "Face IDロック中のウィジェット表示")
        notificationDisplay = container.tolerant(
            AppLockNotificationDisplay.self,
            forKey: .notificationDisplay,
            default: .show, label: "Face IDロック中の通知表示")
        watchHideTitles = container.tolerant(
            Bool.self, forKey: .watchHideTitles,
            default: false, label: "Face IDロック中のWatch表示")
        #else
        enabled = (try? container.decodeIfPresent(
            Bool.self, forKey: .enabled)) ?? false
        delayMinutes = (try? container.decodeIfPresent(
            Int.self, forKey: .delayMinutes)) ?? 0
        widgetDisplay = (try? container.decodeIfPresent(
            AppLockWidgetDisplay.self, forKey: .widgetDisplay)) ?? .show
        notificationDisplay = (try? container.decodeIfPresent(
            AppLockNotificationDisplay.self,
            forKey: .notificationDisplay)) ?? .show
        watchHideTitles = (try? container.decodeIfPresent(
            Bool.self, forKey: .watchHideTitles)) ?? false
        #endif
    }
}

#if os(iOS)
/// Storage and authentication for Face ID lock on iPhone.
///
/// The canonical copy lives in the app's own defaults (one key per
/// field, so the settings screen can bind with @AppStorage); a JSON
/// copy is mirrored into the widget App Group so the widget
/// extension, Live Activities and the share extension can read the
/// same settings without the app running.
enum AppLockStore {
    static let enabledKey = "pocketLink.appLock.enabled"
    static let delayMinutesKey = "pocketLink.appLock.delayMinutes"
    static let widgetDisplayKey = "pocketLink.appLock.widgetDisplay"
    static let notificationDisplayKey = "pocketLink.appLock.notificationDisplay"
    static let watchHideTitlesKey = "pocketLink.appLock.watchHideTitles"

    private static let sharedConfigKey = "appLock.config.v1"
    private static let fallbackGroupID = "group.com.ya-builds.mainichi-chotto.widget"

    /// Current settings from the app's own defaults. In the widget /
    /// share extensions `UserDefaults.standard` is the extension's
    /// own container and has no values, so extension code must use
    /// `loadSharedConfig()` instead.
    static func currentConfig(
        defaults: UserDefaults = .standard
    ) -> AppLockConfig {
        AppLockConfig(
            enabled: defaults.bool(forKey: enabledKey),
            delayMinutes: defaults.integer(forKey: delayMinutesKey),
            widgetDisplay: AppLockWidgetDisplay(
                rawValue: defaults.string(forKey: widgetDisplayKey) ?? ""
            ) ?? .show,
            notificationDisplay: AppLockNotificationDisplay(
                rawValue: defaults.string(forKey: notificationDisplayKey) ?? ""
            ) ?? .show,
            watchHideTitles: defaults.bool(forKey: watchHideTitlesKey)
        ).normalized
    }

    static func saveConfig(
        _ config: AppLockConfig,
        defaults: UserDefaults = .standard
    ) {
        let config = config.normalized
        defaults.set(config.enabled, forKey: enabledKey)
        defaults.set(config.delayMinutes, forKey: delayMinutesKey)
        defaults.set(config.widgetDisplay.rawValue, forKey: widgetDisplayKey)
        defaults.set(
            config.notificationDisplay.rawValue,
            forKey: notificationDisplayKey)
        defaults.set(config.watchHideTitles, forKey: watchHideTitlesKey)
        publishSharedConfig(config)
    }

    // MARK: App Group mirror (widget / Live Activity / share)

    private static var sharedDefaults: UserDefaults? {
        // Same resolution as PhoneWidgetAppGroup / ShareSiteStore:
        // SideStore/AltStore rewrites ALTAppGroups to the signing
        // team's actual group.
        var groupID = fallbackGroupID
        if let groups = Bundle.main.object(
            forInfoDictionaryKey: "ALTAppGroups") as? [String],
           let first = groups.first(where: { !$0.isEmpty }) {
            groupID = first
        }
        guard FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID) != nil else {
            return nil
        }
        return UserDefaults(suiteName: groupID)
    }

    static func publishSharedConfig(_ config: AppLockConfig) {
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(config.normalized) else {
            return
        }
        defaults.set(data, forKey: sharedConfigKey)
        defaults.synchronize()
    }

    /// Settings as seen by extensions. When the App Group copy is
    /// missing (never published, or sharing unavailable) this falls
    /// back to the lock-off default, matching how the other shared
    /// stores fail visibly instead of guessing.
    /// Config for code compiled into both the app and its widget
    /// extension (Live Activity managers): the app's own defaults
    /// win when they hold any lock setting, otherwise the App
    /// Group mirror (the extension's only copy) is used.
    static func surfaceConfig() -> AppLockConfig {
        if UserDefaults.standard.object(forKey: enabledKey) != nil {
            return currentConfig()
        }
        return loadSharedConfig()
    }

    static func loadSharedConfig() -> AppLockConfig {
        guard let data = sharedDefaults?.data(forKey: sharedConfigKey),
              let decoded = try? JSONDecoder().decode(
                AppLockConfig.self, from: data) else {
            return AppLockConfig()
        }
        return decoded.normalized
    }

    // MARK: Authentication

    /// Whether the device can authenticate at all (Face ID / Touch
    /// ID or a passcode). Turning the lock on is refused when this
    /// is false, so the user cannot lock themselves out.
    static var canAuthenticate: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(
            .deviceOwnerAuthentication, error: &error)
    }

    /// Face ID (or Touch ID) with the iPhone passcode as fallback.
    /// Returns false on failure, cancellation, or when the device
    /// has no passcode/biometrics set up.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedFallbackTitle = "パスコードを使う"
        var error: NSError?
        guard context.canEvaluatePolicy(
            .deviceOwnerAuthentication, error: &error) else {
            return false
        }
        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason)
        } catch {
            return false
        }
    }
}
#endif
