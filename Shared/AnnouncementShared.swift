import Foundation
#if os(iOS)
import AlarmKit
import SwiftUI
import UserNotifications
#endif

/// How a timed announcement announces itself. Shared by
/// the Pomodoro phase end and the time signals, so the
/// two settings never drift apart. `soundOnly` is played
/// by the app itself, so it can only ring while the app
/// process is alive; there is no notification fallback
/// for it. `alarm` uses AlarmKit (iOS 26+) and rings
/// even in silent mode, with the system alarm
/// presentation and stop button.
enum AnnouncementMode: String, Codable, Equatable, CaseIterable {
    case none
    case soundOnly
    case notification
    case alarm

    var label: String {
        switch self {
        case .none: return "通知しない"
        case .soundOnly: return "音だけ鳴らす"
        case .notification: return "通常通知で音源を鳴らす"
        case .alarm: return "マナーモードでも音源を鳴らす"
        }
    }
}

/// Sound played by a timed announcement. `standard` is
/// the system notification sound for a normal
/// notification and the system alarm sound for an alarm;
/// the others are short synthesized sounds bundled with
/// the app (no third-party recordings, nothing
/// downloaded). The same bundled file backs the
/// notification sound, the alarm sound, the sound-only
/// playback and the settings preview, so every entrance
/// rings identically.
enum AnnouncementSound: String, Codable, Equatable, CaseIterable {
    case none
    case standard
    case chime
    case bell
    case softTone
    case longChime
    case cuckoo
    case xylophone
    case piano
    case electronic
    case grandfatherClock
    case musicBox
    case bird
    case beep

    var label: String {
        switch self {
        case .none: return "なし"
        case .standard: return "標準"
        case .chime: return "チャイム"
        case .bell: return "ベル"
        case .softTone: return "やさしい音"
        case .longChime: return "長いチャイム"
        case .cuckoo: return "鳩時計"
        case .xylophone: return "木琴"
        case .piano: return "ピアノ"
        case .electronic: return "電子音"
        case .grandfatherClock: return "柱時計"
        case .musicBox: return "オルゴール"
        case .bird: return "小鳥"
        case .beep: return "ピピッ"
        }
    }

    /// Bundled file for this sound. `standard` also has a
    /// file, used where the system sound cannot be played
    /// directly (sound-only playback and preview).
    var fileName: String {
        switch self {
        case .none: return "announcement-silent.caf"
        case .standard: return "pomodoro-end-standard.caf"
        case .chime: return "pomodoro-end-chime.caf"
        case .bell: return "pomodoro-end-bell.caf"
        case .softTone: return "pomodoro-end-soft.caf"
        case .longChime: return "announcement-long-chime.caf"
        case .cuckoo: return "announcement-cuckoo.caf"
        case .xylophone: return "announcement-xylophone.caf"
        case .piano: return "announcement-piano.caf"
        case .electronic: return "announcement-electronic.caf"
        case .grandfatherClock:
            return "announcement-grandfather-clock.caf"
        case .musicBox: return "announcement-music-box.caf"
        case .bird: return "announcement-bird.caf"
        case .beep: return "announcement-beep.caf"
        }
    }
}

/// One announcement choice: how it announces itself and
/// which sound it plays. Stored optionally in the
/// Pomodoro settings and presets: absent means the value
/// was saved before this setting existed, which reads as
/// the default (normal notification, standard sound) in
/// the settings and as "not specified" in a preset or an
/// old backup, leaving the current choice unchanged.
struct AnnouncementSettings: Codable, Equatable {
    var mode: AnnouncementMode = .notification
    var sound: AnnouncementSound = .standard

    static let `default` = AnnouncementSettings()

    private enum CodingKeys: String, CodingKey {
        case mode, sound
    }

    init(
        mode: AnnouncementMode = .notification,
        sound: AnnouncementSound = .standard
    ) {
        self.mode = mode
        self.sound = sound
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown future values fall back to the default
        // instead of failing the whole settings decode.
        mode = try container.decodeIfPresent(
            String.self, forKey: .mode)
            .flatMap(AnnouncementMode.init(rawValue:))
            ?? .notification
        sound = try container.decodeIfPresent(
            String.self, forKey: .sound)
            .flatMap(AnnouncementSound.init(rawValue:))
            ?? .standard
    }
}

// The Pomodoro phase end was the first user of these
// types; its stored values and call sites keep the old
// names as aliases of the one shared definition.
typealias PomodoroEndAlertMode = AnnouncementMode
typealias PomodoroEndSound = AnnouncementSound
typealias PomodoroEndAlertSettings = AnnouncementSettings

#if os(iOS)
/// The one AlarmKit reservation path, shared by the
/// Pomodoro phase end and the time signals: no snooze
/// (no secondary button), the system stop button, and
/// no silent substitution of a normal notification when
/// authorization is missing or the OS is before iOS 26.
enum AnnouncementAlarmScheduler {
    /// Reserves one alarm, requesting authorization first
    /// when the app process can show the prompt. An
    /// extension cannot show the prompt, so it returns
    /// false and the app retries on its next
    /// reconciliation. Returns false without substituting
    /// a normal notification when authorization is denied
    /// or reserving fails.
    @available(iOS 26.0, *)
    static func schedule(
        id: UUID, at date: Date,
        title: String, sound: AnnouncementSound
    ) async -> Bool {
        let manager = AlarmManager.shared
        if manager.authorizationState != .authorized {
            guard Bundle.main.bundleURL.pathExtension
                    != "appex" else { return false }
            let state = try? await manager.requestAuthorization()
            guard state == .authorized else { return false }
        }
        let alertPresentation: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            // The system provides the stop button; no
            // secondary button, so no snooze.
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: title),
                secondaryButton: nil,
                secondaryButtonBehavior: nil)
        } else {
            alertPresentation = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: title),
                stopButton: AlarmButton(
                    text: "停止", textColor: .white,
                    systemImageName: "xmark"),
                secondaryButton: nil,
                secondaryButtonBehavior: nil)
        }
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(
                alert: alertPresentation),
            metadata: AnnouncementAlarmMetadata(),
            tintColor: Color(
                red: 0.92, green: 0.35, blue: 0.25))
        let configuration =
            AlarmManager.AlarmConfiguration.alarm(
                schedule: .fixed(date),
                attributes: attributes,
                sound: sound == .standard
                    ? .default
                    : .named(sound.fileName))
        do {
            // The same ID may still hold a superseded
            // reservation; cancel before scheduling.
            if date > Date() {
                try? manager.cancel(id: id)
            }
            _ = try await manager.schedule(
                id: id, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    /// Cancels one not-yet-fired alarm. Callers never
    /// cancel an alarm whose time has passed: it is
    /// alerting (or already stopped by the user) and
    /// only the user stops it.
    static func cancel(id: UUID) {
        guard #available(iOS 26.0, *) else { return }
        try? AlarmManager.shared.cancel(id: id)
    }

    /// Asks for AlarmKit authorization from a settings
    /// screen when the alarm kind is chosen, so the
    /// prompt appears at choosing time rather than at
    /// the first ring. Returns whether alarms may be
    /// scheduled afterwards.
    @discardableResult
    static func requestAuthorization() async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        if AlarmManager.shared.authorizationState == .authorized {
            return true
        }
        let state = try? await AlarmManager.shared
            .requestAuthorization()
        return state == .authorized
    }

    /// Whether the alarm kind can currently ring, for
    /// the settings note. Nil before iOS 26.
    static var authorizationGranted: Bool? {
        guard #available(iOS 26.0, *) else { return nil }
        return AlarmManager.shared.authorizationState
            == .authorized
    }

    /// The note under the announcement choices when the
    /// alarm kind is chosen, shared by both settings
    /// screens so the wording never drifts.
    static func authorizationNote(granted: Bool?) -> String {
        switch granted {
        case .some(true):
            return "マナーモードでも鳴らす許可はあります。"
        case .some(false):
            return "マナーモードでも鳴らす許可がまだありません。許可がない間は鳴りません（通常通知には変わりません）。選ぶときに許可を確認します。"
        case .none:
            return "マナーモードでも鳴らすにはiOS 26以降が必要です。このiPhoneでは鳴りません（通常通知には変わりません）。"
        }
    }
}

/// Metadata carried by an announcement AlarmKit alarm.
/// Empty: the presentation title already says what rang,
/// and no countdown presentation is used, so no
/// widget-side Live Activity content is needed.
@available(iOS 26.0, *)
struct AnnouncementAlarmMetadata: AlarmMetadata {}

extension AnnouncementSound {
    /// The notification sound for this choice: nil for
    /// `none` (a silent notification), the system sound
    /// for `standard`, the bundled file otherwise.
    var notificationSound: UNNotificationSound? {
        switch self {
        case .none: return nil
        case .standard: return .default
        default:
            return UNNotificationSound(
                named: UNNotificationSoundName(fileName))
        }
    }
}
#endif
