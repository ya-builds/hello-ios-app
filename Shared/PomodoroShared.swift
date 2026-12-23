import Foundation
#if os(iOS)
import UserNotifications
#endif

/// Independent Pomodoro timer state shared by the iPhone app and its
/// widget extension through the existing widget App Group. It is not a
/// task and is deliberately not attached to a site/task card.
struct PomodoroSettings: Codable, Equatable {
    var focusMinutes: Int = 25
    var breakMinutes: Int = 5
    var longBreakEvery: Int = 4
    var longBreakMinutes: Int = 15
    /// Show the running timer on the Lock Screen and Dynamic Island.
    var liveActivityEnabled: Bool = true
    /// Keep today's remaining count on the Lock Screen.
    var remainingLiveActivityEnabled: Bool = true

    init(
        focusMinutes: Int = 25,
        breakMinutes: Int = 5,
        longBreakEvery: Int = 4,
        longBreakMinutes: Int = 15,
        liveActivityEnabled: Bool = true,
        remainingLiveActivityEnabled: Bool = true
    ) {
        self.focusMinutes = focusMinutes
        self.breakMinutes = breakMinutes
        self.longBreakEvery = longBreakEvery
        self.longBreakMinutes = longBreakMinutes
        self.liveActivityEnabled = liveActivityEnabled
        self.remainingLiveActivityEnabled = remainingLiveActivityEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case focusMinutes
        case breakMinutes
        case longBreakEvery
        case longBreakMinutes
        case liveActivityEnabled
        case remainingLiveActivityEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        focusMinutes = try container.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 25
        breakMinutes = try container.decodeIfPresent(Int.self, forKey: .breakMinutes) ?? 5
        longBreakEvery = try container.decodeIfPresent(Int.self, forKey: .longBreakEvery) ?? 4
        longBreakMinutes = try container.decodeIfPresent(Int.self, forKey: .longBreakMinutes) ?? 15
        // Settings and backups saved before Live Activities existed
        // have no value here; the feature defaults to on.
        liveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .liveActivityEnabled
        ) ?? true
        remainingLiveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .remainingLiveActivityEnabled
        ) ?? true
    }

    var normalized: PomodoroSettings {
        PomodoroSettings(
            focusMinutes: min(max(focusMinutes, 1), 240),
            breakMinutes: min(max(breakMinutes, 1), 120),
            longBreakEvery: min(max(longBreakEvery, 1), 20),
            longBreakMinutes: min(max(longBreakMinutes, 1), 180),
            liveActivityEnabled: liveActivityEnabled,
            remainingLiveActivityEnabled: remainingLiveActivityEnabled
        )
    }
}

enum PomodoroPhase: String, Codable, Equatable {
    case idle
    case focus
    case breakTime
    case longBreak
    case awaitingBreak
    case awaitingFocus

    var isRunningPhase: Bool {
        self == .focus || self == .breakTime || self == .longBreak
    }

    var isBreak: Bool {
        self == .breakTime || self == .longBreak
    }

    var label: String {
        switch self {
        case .idle: return "ポモドーロ"
        case .focus: return "集中"
        case .breakTime: return "休憩"
        case .longBreak: return "長い休憩"
        case .awaitingBreak: return "集中おわり"
        case .awaitingFocus: return "休憩おわり"
        }
    }
}

struct PomodoroState: Codable, Equatable {
    var phase: PomodoroPhase = .idle
    var startedAt: Date?
    var endsAt: Date?
    var pausedRemainingSeconds: Int?
    var phaseDurationSeconds: Int = 0
    var completedFocusCount: Int = 0
    var updatedAt: Date = Date()

    var isPaused: Bool { pausedRemainingSeconds != nil }

    func remainingSeconds(at date: Date = Date()) -> Int {
        if let pausedRemainingSeconds {
            return max(0, pausedRemainingSeconds)
        }
        guard phase.isRunningPhase, let endsAt else { return 0 }
        return max(0, Int(ceil(endsAt.timeIntervalSince(date))))
    }

    /// The state as it should be displayed at `date`. A running phase
    /// whose end has passed becomes an awaiting-choice state; the
    /// caller decides whether to persist that transition.
    func effective(at date: Date = Date()) -> PomodoroState {
        guard phase.isRunningPhase, !isPaused,
              let endsAt, endsAt <= date else {
            return self
        }
        var copy = self
        if phase == .focus {
            copy.completedFocusCount += 1
            copy.phase = .awaitingBreak
        } else {
            copy.phase = .awaitingFocus
        }
        copy.startedAt = nil
        copy.endsAt = nil
        copy.pausedRemainingSeconds = nil
        copy.updatedAt = endsAt
        return copy
    }

    mutating func startFocus(settings: PomodoroSettings, at date: Date = Date()) {
        let settings = settings.normalized
        phase = .focus
        phaseDurationSeconds = settings.focusMinutes * 60
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(phaseDurationSeconds))
        pausedRemainingSeconds = nil
        updatedAt = date
    }

    mutating func startBreak(settings: PomodoroSettings, at date: Date = Date()) {
        let settings = settings.normalized
        let isLong = completedFocusCount > 0
            && completedFocusCount % settings.longBreakEvery == 0
        phase = isLong ? .longBreak : .breakTime
        phaseDurationSeconds = (isLong ? settings.longBreakMinutes : settings.breakMinutes) * 60
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(phaseDurationSeconds))
        pausedRemainingSeconds = nil
        updatedAt = date
    }

    mutating func pause(at date: Date = Date()) {
        let current = effective(at: date)
        self = current
        guard phase.isRunningPhase, !isPaused else { return }
        pausedRemainingSeconds = remainingSeconds(at: date)
        endsAt = nil
        updatedAt = date
    }

    mutating func resume(at date: Date = Date()) {
        guard phase.isRunningPhase, let remaining = pausedRemainingSeconds else { return }
        pausedRemainingSeconds = nil
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(max(1, remaining)))
        updatedAt = date
    }

    mutating func end(at date: Date = Date()) {
        self = PomodoroState(updatedAt: date)
    }
}

enum PomodoroStore {
    static var appGroupID: String { PhoneWidgetAppGroup.id }
    static var isAppGroupAvailable: Bool { PhoneWidgetAppGroup.isAvailable }
    private static let settingsKey = "pomodoro.settings.v1"
    private static let stateKey = "pomodoro.state.v1"

    private static var defaults: UserDefaults? {
        PhoneWidgetAppGroup.defaults
    }

    static func loadSettings() -> PomodoroSettings {
        guard let data = defaults?.data(forKey: settingsKey),
              let decoded = try? JSONDecoder().decode(PomodoroSettings.self, from: data) else {
            return PomodoroSettings()
        }
        return decoded.normalized
    }

    static func saveSettings(_ settings: PomodoroSettings) {
        if let data = try? JSONEncoder().encode(settings.normalized) {
            defaults?.set(data, forKey: settingsKey)
            defaults?.synchronize()
        }
    }

    static func loadStoredState() -> PomodoroState? {
        guard let data = defaults?.data(forKey: stateKey),
              let decoded = try? JSONDecoder().decode(PomodoroState.self, from: data) else {
            return nil
        }
        return decoded
    }

    static func loadState() -> PomodoroState {
        loadStoredState() ?? PomodoroState()
    }

    static func saveState(_ state: PomodoroState) {
        // Never let an older state overwrite a newer one. In
        // particular, persisting a finished phase (whose updatedAt is
        // the phase end) must not clobber a focus session the widget
        // started after that moment.
        if let stored = loadStoredState(), stored.updatedAt > state.updatedAt { return }
        if let data = try? JSONEncoder().encode(state) {
            defaults?.set(data, forKey: stateKey)
            defaults?.synchronize()
        }
    }

    /// Loads the state and persists a finished phase as awaiting the
    /// user's next choice.
    @discardableResult
    static func loadEffectiveState(at date: Date = Date()) -> PomodoroState {
        let stored = loadState()
        let effective = stored.effective(at: date)
        if effective != stored {
            saveState(effective)
            // If a newer state (for example a widget start) won the
            // race, show that instead of the finished phase.
            if let current = loadStoredState(),
               current.updatedAt > effective.updatedAt {
                return current
            }
        }
        return effective
    }

    /// Applies a widget/app action string and returns the new state.
    @discardableResult
    static func perform(action: String, at date: Date = Date()) -> PomodoroState {
        let settings = loadSettings()
        var state = loadEffectiveState(at: date)
        switch action {
        case "startFocus":
            if state.phase == .idle || state.phase == .awaitingFocus {
                state.startFocus(settings: settings, at: date)
            }
        case "startBreak":
            if state.phase == .awaitingBreak {
                state.startBreak(settings: settings, at: date)
            }
        case "pause":
            state.pause(at: date)
        case "resume":
            state.resume(at: date)
        case "togglePause":
            if state.isPaused {
                state.resume(at: date)
            } else {
                state.pause(at: date)
            }
        case "end":
            state.end(at: date)
        default:
            break
        }
        saveState(state)
        let saved = loadStoredState()
        let result = (saved?.updatedAt ?? .distantPast) > state.updatedAt ? saved! : state
        schedulePhaseEndNotification(for: result)
        #if os(iOS)
        PomodoroLiveActivityManager.sync(state: result, settings: settings)
        #endif
        return result
    }

    static func formatRemaining(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    /// Schedules (or cancels) the single phase-end notification. The
    /// widget extension calls this too, so starting from the widget
    /// does not depend on the app being opened before the phase ends.
    static func schedulePhaseEndNotification(for state: PomodoroState) {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        if defaults?.object(forKey: "notification.enabled.v1") != nil,
           defaults?.bool(forKey: "notification.enabled.v1") != true {
            center.removePendingNotificationRequests(withIdentifiers: ["pomodoro.phaseEnd"])
            return
        }
        let identifier = "pomodoro.phaseEnd"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard state.phase.isRunningPhase, !state.isPaused,
              let endsAt = state.endsAt, endsAt > Date() else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "ポモドーロ"
        content.body = state.phase == .focus
            ? "集中が終わりました。休憩する？"
            : "休憩が終わりました。始める？"
        content.sound = .default
        content.categoryIdentifier = "pomodoro.phaseEnd"
        content.userInfo = ["kind": "pomodoro"]
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: endsAt)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        #endif
    }
}
