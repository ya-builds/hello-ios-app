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
        // Choice names and order live in AppSettings.
        AppSettings.choiceLabel(
            .appLockWidgetDisplay, value: rawValue) ?? rawValue
    }
}

/// Whether notifications carry their usual text while Face ID lock
/// is on, or only a generic line.
enum AppLockNotificationDisplay: String, Codable, Equatable, CaseIterable {
    case show
    case hide

    var label: String {
        AppSettings.choiceLabel(
            .appLockNotificationDisplay, value: rawValue)
            ?? rawValue
    }
}

/// Face ID lock settings. The default (lock off) is exactly the
/// behaviour before this feature existed, so older data and older
/// backups need no migration.
struct AppLockConfig: Codable, Equatable {
    // Initial values are defined once in AppSettings.
    var enabled: Bool = AppSettings.defaultBool(.appLockEnabled)
    /// Minutes away from the app before it locks again:
    /// 0 = すぐ, 1, 5.
    var delayMinutes: Int = AppSettings.defaultInt(
        .appLockDelayMinutes)
    var widgetDisplay: AppLockWidgetDisplay =
        AppLockWidgetDisplay(
            rawValue: AppSettings.defaultString(
                .appLockWidgetDisplay)) ?? .show
    var notificationDisplay: AppLockNotificationDisplay =
        AppLockNotificationDisplay(
            rawValue: AppSettings.defaultString(
                .appLockNotificationDisplay)) ?? .show
    /// Hide entry titles on the Apple Watch while the lock is on.
    var watchHideTitles: Bool = AppSettings.defaultBool(
        .appLockWatchHideTitles)

    var normalized: AppLockConfig {
        AppLockConfig(
            enabled: enabled,
            delayMinutes: AppSettings.choices(.appLockDelayMinutes)
                .contains { Int($0.value) == delayMinutes }
                ? delayMinutes
                : AppSettings.defaultInt(.appLockDelayMinutes),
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
            default: AppSettings.defaultBool(.appLockEnabled),
            label: AppSettings.label(.appLockEnabled))
        delayMinutes = container.tolerant(
            Int.self, forKey: .delayMinutes,
            default: AppSettings.defaultInt(.appLockDelayMinutes),
            label: AppSettings.label(.appLockDelayMinutes))
        widgetDisplay = container.tolerant(
            AppLockWidgetDisplay.self, forKey: .widgetDisplay,
            default: AppLockConfig().widgetDisplay,
            label: AppSettings.label(.appLockWidgetDisplay))
        notificationDisplay = container.tolerant(
            AppLockNotificationDisplay.self,
            forKey: .notificationDisplay,
            default: AppLockConfig().notificationDisplay,
            label: AppSettings.label(
                .appLockNotificationDisplay))
        watchHideTitles = container.tolerant(
            Bool.self, forKey: .watchHideTitles,
            default: AppSettings.defaultBool(
                .appLockWatchHideTitles),
            label: AppSettings.label(.appLockWatchHideTitles))
        #else
        let initial = AppLockConfig()
        enabled = (try? container.decodeIfPresent(
            Bool.self, forKey: .enabled)) ?? initial.enabled
        delayMinutes = (try? container.decodeIfPresent(
            Int.self, forKey: .delayMinutes)) ?? initial.delayMinutes
        widgetDisplay = (try? container.decodeIfPresent(
            AppLockWidgetDisplay.self, forKey: .widgetDisplay))
            ?? initial.widgetDisplay
        notificationDisplay = (try? container.decodeIfPresent(
            AppLockNotificationDisplay.self,
            forKey: .notificationDisplay))
            ?? initial.notificationDisplay
        watchHideTitles = (try? container.decodeIfPresent(
            Bool.self, forKey: .watchHideTitles))
            ?? initial.watchHideTitles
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
    // Keys and initial values are defined once in AppSettings.
    static var enabledKey: String {
        AppSettings.definition(.appLockEnabled).storageKey
    }
    static var delayMinutesKey: String {
        AppSettings.definition(.appLockDelayMinutes).storageKey
    }
    static var widgetDisplayKey: String {
        AppSettings.definition(.appLockWidgetDisplay).storageKey
    }
    static var notificationDisplayKey: String {
        AppSettings.definition(.appLockNotificationDisplay).storageKey
    }
    static var watchHideTitlesKey: String {
        AppSettings.definition(.appLockWatchHideTitles).storageKey
    }

    private static let sharedConfigKey = "appLock.config.v1"

    /// Current settings from the app's own defaults. In the widget /
    /// share extensions `UserDefaults.standard` is the extension's
    /// own container and has no values, so extension code must use
    /// `loadSharedConfig()` instead.
    static func currentConfig(
        defaults: UserDefaults = .standard
    ) -> AppLockConfig {
        AppLockConfig(
            enabled: AppSettings.bool(.appLockEnabled, defaults: defaults),
            delayMinutes: AppSettings.int(
                .appLockDelayMinutes, defaults: defaults),
            widgetDisplay: AppLockWidgetDisplay(
                rawValue: AppSettings.string(
                    .appLockWidgetDisplay, defaults: defaults)
            ) ?? .show,
            notificationDisplay: AppLockNotificationDisplay(
                rawValue: AppSettings.string(
                    .appLockNotificationDisplay, defaults: defaults)
            ) ?? .show,
            watchHideTitles: AppSettings.bool(
                .appLockWatchHideTitles, defaults: defaults)
        ).normalized
    }

    static func saveConfig(
        _ config: AppLockConfig,
        defaults: UserDefaults = .standard
    ) {
        let config = config.normalized
        AppSettings.set(
            .bool(config.enabled), for: .appLockEnabled,
            defaults: defaults)
        AppSettings.set(
            .int(config.delayMinutes), for: .appLockDelayMinutes,
            defaults: defaults)
        AppSettings.set(
            .string(config.widgetDisplay.rawValue),
            for: .appLockWidgetDisplay, defaults: defaults)
        AppSettings.set(
            .string(config.notificationDisplay.rawValue),
            for: .appLockNotificationDisplay, defaults: defaults)
        AppSettings.set(
            .bool(config.watchHideTitles),
            for: .appLockWatchHideTitles, defaults: defaults)
        publishSharedConfig(config)
    }

    // MARK: App Group mirror (widget / Live Activity / share)

    private static var sharedDefaults: UserDefaults? {
        AppGroupResolver.defaults(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static func publishSharedConfig(_ config: AppLockConfig) {
        StoredJSON.save(
            config.normalized, key: sharedConfigKey,
            defaults: sharedDefaults, synchronize: true)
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
        StoredJSON.load(
            AppLockConfig.self, key: sharedConfigKey,
            defaults: sharedDefaults)?.normalized ?? AppLockConfig()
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
