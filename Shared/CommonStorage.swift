import Foundation

// Not in the public SDK headers; resolved from the
// Security framework at link time. Used only to read
// this process's own App Group entitlement.
@_silgen_name("SecTaskCreateFromSelf")
private func SecTaskCreateFromSelf(
    _ allocator: CFAllocator?) -> CFTypeRef?

@_silgen_name("SecTaskCopyValueForEntitlement")
private func SecTaskCopyValueForEntitlement(
    _ task: CFTypeRef, _ entitlement: CFString,
    _ error: UnsafeMutablePointer<CFError?>?) -> CFTypeRef?

/// The one App Group resolution used by the iPhone app, its
/// widget / share extensions and the Watch app.
///
/// SideStore/AltStore rewrites the `ALTAppGroups` Info.plist
/// entry to the signing team's actual App Group when
/// re-signing, so the value in the bundle wins over the fixed
/// fallback for the phone group. The Watch group has no
/// `ALTAppGroups` entry, so its fallback is what resolves.
///
/// Availability is checked through the group container:
/// `UserDefaults(suiteName:)` alone can return an object even
/// when the signed profile does not actually grant the group
/// (for example SideStore's "Use Main Profile"), and writing
/// to it would silently land in a container the other process
/// cannot see.
enum AppGroupResolver {
    /// The group shared by the iPhone app and its extensions.
    static let phoneFallbackID =
        "group.com.ya-builds.mainichi-chotto.widget"
    /// The group shared by the Watch app and its complication.
    static let watchFallbackID =
        "group.com.ya-builds.mainichi-chotto.watch"

    static func id(fallbackID: String) -> String {
        if let groups = Bundle.main.object(
            forInfoDictionaryKey: "ALTAppGroups") as? [String],
           let first = groups.first(where: { !$0.isEmpty }) {
            return first
        }
        // Signers such as iloader provision a team App
        // Group without writing ALTAppGroups. Read the
        // groups this process was actually signed with
        // and use one whose container is reachable, so
        // direct iloader installs link up the same way.
        var candidates = signedAppGroups()
        // iloader-style signers register the group as
        // group.<bundle id> (the bundle id itself may
        // carry a team suffix). Try those shapes too;
        // only a reachable container is ever used.
        if let bundleID = Bundle.main.bundleIdentifier {
            candidates.append("group.\(bundleID)")
            let parts = bundleID.split(separator: ".")
            if parts.count > 3 {
                candidates.append(
                    "group."
                        + parts.dropLast()
                            .joined(separator: "."))
            }
        }
        candidates.append(fallbackID)
        let reachable = candidates.filter {
            FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: $0)
                != nil
        }
        if let match = reachable.first(where: {
            $0.contains("mainichi-chotto")
        }) ?? reachable.first {
            return match
        }
        return fallbackID
    }

    /// App Groups in this process's own signature, read
    /// through the Security framework's task API. Empty
    /// when the API is unavailable or no group was
    /// granted; callers then use the fallback ID.
    /// For the settings diagnostic: what this process
    /// was signed with, so a signer that strips the
    /// group can be told apart from a name mismatch.
    static var signedGroupsDiagnostic: String {
        let signed = signedAppGroups()
        let alt = (Bundle.main.object(
            forInfoDictionaryKey: "ALTAppGroups")
            as? [String]) ?? []
        return "署名App Group: "
            + (signed.isEmpty
                ? "なし" : signed.joined(separator: ", "))
            + " / ALTAppGroups: "
            + (alt.isEmpty
                ? "なし" : alt.joined(separator: ", "))
            + " / Bundle ID: "
            + (Bundle.main.bundleIdentifier ?? "不明")
    }

    private static func signedAppGroups() -> [String] {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(
                task,
                "com.apple.security.application-groups"
                    as CFString,
                nil)
        else { return [] }
        return (value as? [String]) ?? []
    }

    static func isAvailable(fallbackID: String) -> Bool {
        let groupID = id(fallbackID: fallbackID)
        return FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID) != nil
            && UserDefaults(suiteName: groupID) != nil
    }

    /// Shared defaults, or nil when the group is not actually
    /// granted, so the failure is visible instead of splitting
    /// the data into a container nobody else can see.
    static func defaults(fallbackID: String) -> UserDefaults? {
        guard isAvailable(fallbackID: fallbackID) else { return nil }
        return UserDefaults(suiteName: id(fallbackID: fallbackID))
    }

    static func containerURL(fallbackID: String) -> URL? {
        guard isAvailable(fallbackID: fallbackID) else { return nil }
        return FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier:
                id(fallbackID: fallbackID))
    }
}

/// JSON values in UserDefaults, in one place. Every store
/// that kept its own encode/decode pair now goes through
/// here, so the coding rules (plain JSONEncoder/JSONDecoder,
/// no date strategy) cannot drift between entrances.
///
/// This only replaces the mechanical read/write. Callers keep
/// their own meaning: normalisation, newest-wins
/// reconciliation, protected/unreadable handling and any
/// `synchronize()` they already did (pass `synchronize: true`
/// to keep exactly that durability).
enum StoredJSON {
    /// Plain JSON coding for values that travel as Data
    /// (WatchConnectivity payloads and the like), with the
    /// same coding rules as the stored values below.
    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(
        _ type: T.Type, from data: Data?
    ) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func load<T: Decodable>(
        _ type: T.Type, key: String,
        defaults: UserDefaults?
    ) -> T? {
        decode(type, from: defaults?.data(forKey: key))
    }

    /// A JSON value stored as a UTF-8 string (the @AppStorage
    /// string settings that carry a small JSON document).
    static func loadStringEncoded<T: Decodable>(
        _ type: T.Type, raw: String?
    ) -> T? {
        guard let raw, !raw.isEmpty else { return nil }
        return decode(type, from: raw.data(using: .utf8))
    }

    static func loadStringEncoded<T: Decodable>(
        _ type: T.Type, key: String,
        defaults: UserDefaults?
    ) -> T? {
        loadStringEncoded(type, raw: defaults?.string(forKey: key))
    }

    @discardableResult
    static func save<T: Encodable>(
        _ value: T, key: String,
        defaults: UserDefaults?,
        synchronize: Bool = false
    ) -> Bool {
        guard let defaults, let data = encode(value) else {
            return false
        }
        defaults.set(data, forKey: key)
        if synchronize { defaults.synchronize() }
        return true
    }

    static func stringEncoded<T: Encodable>(_ value: T) -> String? {
        guard let data = encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// The one notification master switch (the 「通知」 toggle).
///
/// Remaining-item notifications, reminders / signing / backup
/// notices, the Pomodoro phase-end announcement and time
/// signals all read this single value (the alarm kind of the
/// Pomodoro phase end and of a time signal is the exception:
/// it rings even when this is off); nothing copies
/// it into another key any
/// more. The storage key is the one the Pomodoro copy used to
/// live under, kept so a widget extension that runs before
/// the updated app has migrated still sees the last value the
/// toggle had. The app process keeps the same key in its own
/// defaults and in the App Group (one logical value, two
/// containers, like the Pomodoro settings), so the switch
/// still works when sharing is unavailable and reaches the
/// widget as soon as sharing is granted.
///
/// Migration from the old shape (the value inside the
/// remaining-notification settings JSON, with copies for
/// reminders and Pomodoro) is done by
/// `RemainingNotificationSettings.migrateMasterEnabledIfNeeded`
/// in the app: the settings-screen value wins over any copy.
enum NotificationMasterStore {
    static let key = "notification.enabled.v1"

    /// Process-local storage. A widget extension's standard
    /// defaults are a third, app-invisible container, so
    /// extensions use only the App Group.
    private static var localDefaults: UserDefaults? {
        Bundle.main.bundleURL.pathExtension == "appex"
            ? nil : .standard
    }

    private static var sharedDefaults: UserDefaults? {
        AppGroupResolver.defaults(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    /// The current value, or nil when it has never been set
    /// (a fresh install before the notification store first
    /// ran, or an extension that cannot see the group).
    /// Callers that historically treated "never set" as on
    /// keep doing so explicitly.
    static func currentValue() -> Bool? {
        // The app process is the only writer, so its local
        // copy wins: it is also the copy that kept changing
        // while sharing was unavailable, when the shared copy
        // could not be updated. Extensions have no local copy
        // and read the shared one.
        if let local = localDefaults,
           local.object(forKey: key) != nil {
            return local.bool(forKey: key)
        }
        if let shared = sharedDefaults,
           shared.object(forKey: key) != nil {
            return shared.bool(forKey: key)
        }
        return nil
    }

    static func setValue(_ enabled: Bool) {
        localDefaults?.set(enabled, forKey: key)
        sharedDefaults?.set(enabled, forKey: key)
    }

    /// Whether either container already holds a value. Used
    /// by the migration to tell "the old Pomodoro copy is the
    /// only record" apart from "never set".
    static var hasStoredValue: Bool { currentValue() != nil }
}
