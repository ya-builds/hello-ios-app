import SwiftUI
import HealthKit

// MARK: - HealthKit step goal

enum HealthStepsMode: String, Codable, CaseIterable, Identifiable, Equatable {
    case daily
    case weekly

    var id: String { rawValue }
    var label: String { self == .daily ? "日ごと" : "週ごと" }
    var points: Int { self == .daily ? 1 : 7 }
    var periodDays: Int { self == .daily ? 1 : 7 }
}

/// One configuration taking effect from a logical day. Keeping the
/// history lets a check after a few days away judge each past period
/// with the goal that applied to that period, instead of today's goal.
struct HealthStepsSegment: Codable, Equatable {
    var effectiveLogicalDay: Date
    var mode: HealthStepsMode
    var goal: Int

    init(effectiveLogicalDay: Date, mode: HealthStepsMode, goal: Int) {
        self.effectiveLogicalDay = effectiveLogicalDay
        self.mode = mode
        self.goal = goal
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        effectiveLogicalDay = try container.decode(Date.self, forKey: .effectiveLogicalDay)
        mode = try container.decodeIfPresent(HealthStepsMode.self, forKey: .mode) ?? .daily
        goal = container.tolerantInt(
            forKey: .goal, default: 5_000,
            label: "ヘルスケア歩数の目標", range: 2_000...20_000)
    }
}

struct HealthStepsState: Codable, Equatable {
    var enabled: Bool = false
    /// The latest selected configuration. While a change is waiting
    /// for the next day/week this is the pending configuration; the
    /// segment history says what applies to the current period.
    var mode: HealthStepsMode = .daily
    var goal: Int = 5_000
    /// Logical day the current run of the integration was turned on.
    /// Kept as a record (and to seed the first segment); it is not a
    /// lower bound for judging, which goes back 60 days regardless
    /// of when the integration was on or off.
    var activatedLogicalDay: Date?
    var segments: [HealthStepsSegment] = []
    /// "daily|2026-12-24" / "weekly|2026-12-21" (Monday) keys that
    /// have already been paid, so a period is never paid twice.
    var awardedPeriodKeys: [String] = []
    var lastEnabledLogicalDay: Date?
    var disabledLogicalDay: Date?

    /// The state an existing install that never stored
    /// this setting keeps: off, daily, 5,000 steps. The
    /// decoder fallbacks below keep the same meaning for a
    /// stored / backed-up state with missing fields.
    init() {}

    /// The initial state for a new install, a settings
    /// reset and a backup without health settings: weekly,
    /// 2,000 steps a day, and turned on through
    /// `HealthStepsStore.setEnabled(true, ...)`, which asks
    /// for permission and fills in the activation day and
    /// segments. It is stored off until that runs, so the
    /// switch never reads on without a check behind it.
    static var initial: HealthStepsState {
        var state = HealthStepsState()
        state.mode = .weekly
        state.goal = 2_000
        return state
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        mode = try container.decodeIfPresent(HealthStepsMode.self, forKey: .mode) ?? .daily
        goal = container.tolerantInt(
            forKey: .goal, default: 5_000,
            label: "ヘルスケア歩数の目標", range: 2_000...20_000)
        activatedLogicalDay = try container.decodeIfPresent(Date.self, forKey: .activatedLogicalDay)
        segments = try container.decodeIfPresent([HealthStepsSegment].self, forKey: .segments) ?? []
        awardedPeriodKeys = try container.decodeIfPresent([String].self, forKey: .awardedPeriodKeys) ?? []
        lastEnabledLogicalDay = try container.decodeIfPresent(Date.self, forKey: .lastEnabledLogicalDay)
        disabledLogicalDay = try container.decodeIfPresent(Date.self, forKey: .disabledLogicalDay)
    }
}

@MainActor
final class HealthStepsStore: ObservableObject {
    @Published private(set) var state = HealthStepsState()
    @Published private(set) var currentSteps: Int?
    @Published private(set) var currentTarget: Int?
    @Published private(set) var currentMode: HealthStepsMode = .daily
    @Published private(set) var currentAchieved = false
    @Published private(set) var statusText: String?
    /// Why turning on / reading failed, shown even while off so a
    /// switch that bounces back never fails silently.
    @Published private(set) var failureGuidance: String?
    @Published private(set) var failureDiagnostic: String?
    @Published private(set) var isChecking = false
    /// Period key the published current values belong to.
    private var checkedPeriodKey: String?

    private let healthStore = HKHealthStore()
    private var stateKey: String { AppSettings.key(.healthSteps) }

    /// Set only by the new-install seed: the initial state
    /// is stored, and the first screen turns it on (asking
    /// for permission) once. A restore that carries health
    /// settings clears it without asking; a restore without
    /// them activates right after the restore instead.
    static let initialActivationPendingKey =
        "pocketLink.healthSteps.initialActivationPending"
    static var isInitialActivationPending: Bool {
        UserDefaults.standard.bool(
            forKey: initialActivationPendingKey)
    }
    static func clearInitialActivationPending() {
        UserDefaults.standard.removeObject(
            forKey: initialActivationPendingKey)
    }

    /// New-install seed, called only for a genuine first
    /// launch: stores the initial state and marks the
    /// first-screen activation, unless a state is already
    /// stored (which a first launch does not have).
    static func seedNewInstallInitial(
        defaults: UserDefaults = .standard
    ) {
        let key = AppSettings.key(.healthSteps)
        guard defaults.object(forKey: key) == nil else { return }
        StoredJSON.save(
            HealthStepsState.initial, key: key,
            defaults: defaults)
        defaults.set(true, forKey: initialActivationPendingKey)
    }
    private var rerunRequested = false

    init() {
        // Awarded period keys are centre data (the ledger that
        // prevents paying a period twice) and live in the
        // database; the rest of the state is a setting. Loading
        // the ledger first also runs migration when legacy data
        // is still present, which separates the two. Any awarded
        // keys still inside the stored setting (migration not
        // run, e.g. a startup contradiction) are unioned in, so
        // they are never lost or paid again.
        let awarded = Set(CoreDatabase.loadHealthAwards())
        if let decoded = StoredJSON.load(
            HealthStepsState.self, key: stateKey,
            defaults: .standard) {
            var next = Self.normalised(decoded)
            next.awardedPeriodKeys = Array(
                awarded.union(next.awardedPeriodKeys)).sorted()
            state = next
        } else if !awarded.isEmpty {
            var next = HealthStepsState()
            next.awardedPeriodKeys = awarded.sorted()
            state = next
        }
    }

    var enabled: Bool { state.enabled }
    var mode: HealthStepsMode { state.mode }
    var goal: Int { state.goal }

    /// Copy shared with the iPhone widget and Watch complication.
    /// It is refreshed only when the app checks HealthKit (launch,
    /// foreground, rollover, or a settings change); the surfaces
    /// themselves never query HealthKit.
    func displaySnapshot(boundary: DayBoundary) -> HealthStepsDisplaySnapshot {
        let today = boundary.logicalDate(for: Date())
        guard state.enabled else {
            return HealthStepsDisplaySnapshot(
                enabled: false, mode: state.mode.rawValue, steps: nil,
                target: nil, achieved: false, periodStartLogicalDay: nil,
                updatedAt: Date())
        }
        let segment = segment(forPeriodStart: today)
            ?? HealthStepsSegment(effectiveLogicalDay: today, mode: state.mode, goal: state.goal)
        let periodStart = segment.mode == .weekly ? Self.monday(of: today) : today
        let target = segment.mode == .weekly ? segment.goal * 7 : segment.goal
        let key = "\(segment.mode.rawValue)|\(Self.dayKey(periodStart))"
        // Only reuse the checked values when they belong to this
        // period; after rollover the surfaces must not show
        // yesterday's steps as today's before the morning check.
        let checkedCurrent = checkedPeriodKey == key
        return HealthStepsDisplaySnapshot(
            enabled: true,
            mode: segment.mode.rawValue,
            steps: checkedCurrent ? currentSteps : nil,
            target: target,
            achieved: state.awardedPeriodKeys.contains(key)
                || (checkedCurrent && currentAchieved),
            periodStartLogicalDay: periodStart,
            updatedAt: Date())
    }

    /// The day a waiting configuration change starts to apply, if any.
    var pendingEffectiveDay: Date? {
        let today = DayBoundary().logicalDate(for: Date())
        return state.segments
            .map(\.effectiveLogicalDay)
            .filter { $0 > today }
            .min()
    }

    static func normalisedGoal(_ value: Int) -> Int {
        let rounded = Int((Double(value) / 500).rounded()) * 500
        return min(max(rounded, 2_000), 20_000)
    }

    private static func normalised(_ input: HealthStepsState) -> HealthStepsState {
        var state = input
        state.goal = normalisedGoal(state.goal)
        state.segments = state.segments
            .map { segment in
                var segment = segment
                segment.effectiveLogicalDay = Calendar.current.startOfDay(for: segment.effectiveLogicalDay)
                segment.goal = normalisedGoal(segment.goal)
                return segment
            }
            .sorted { $0.effectiveLogicalDay < $1.effectiveLogicalDay }
        if let day = state.activatedLogicalDay {
            state.activatedLogicalDay = Calendar.current.startOfDay(for: day)
        }
        if let day = state.lastEnabledLogicalDay {
            state.lastEnabledLogicalDay = Calendar.current.startOfDay(for: day)
        }
        if let day = state.disabledLogicalDay {
            state.disabledLogicalDay = Calendar.current.startOfDay(for: day)
        }
        state.awardedPeriodKeys = Array(Set(state.awardedPeriodKeys)).sorted()
        if state.enabled {
            if state.activatedLogicalDay == nil {
                state.activatedLogicalDay = DayBoundary().logicalDate(for: Date())
            }
            if state.segments.isEmpty, let activated = state.activatedLogicalDay {
                state.segments = [HealthStepsSegment(
                    effectiveLogicalDay: activated, mode: state.mode, goal: state.goal)]
            }
        }
        return state
    }

    /// Settings stay in UserDefaults; the awarded-period ledger
    /// goes to the database and is written empty in the setting,
    /// so the two never drift apart. While points are protected
    /// by the startup check, or before the first database
    /// exists, the ledger is kept inside the setting exactly as
    /// before instead of being dropped.
    private func save() {
        let canSaveLedger = !StartupGuard.isProtected("points")
            && (CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists)
        var stored = state
        if canSaveLedger {
            stored.awardedPeriodKeys = []
        }
        StoredJSON.save(stored, key: stateKey, defaults: .standard)
        if canSaveLedger {
            CoreDatabase.saveHealthAwards(state.awardedPeriodKeys)
        }
    }

    // MARK: Backup

    func exportState() -> HealthStepsState {
        var next = state
        next.awardedPeriodKeys = Array(
            Set(next.awardedPeriodKeys)
                .union(CoreDatabase.loadHealthAwards())).sorted()
        return next
    }

    /// A missing state (older backup) returns to the
    /// initial state; the caller then turns it on, asking
    /// for permission, after the restore. A state the file
    /// carries is used as written and never asks by itself.
    /// Awarded keys already on this device are always kept, so
    /// restoring a backup can never pay a period twice.
    func importState(_ imported: HealthStepsState?) {
        // The file's state (or the activation right after
        // this restore) replaces any pending first-screen
        // activation from the new-install seed.
        Self.clearInitialActivationPending()
        let keptAwarded = Set(state.awardedPeriodKeys)
        var next = Self.normalised(
            imported ?? HealthStepsState.initial)
        next.awardedPeriodKeys = Array(keptAwarded.union(next.awardedPeriodKeys)).sorted()
        state = next
        currentSteps = nil
        currentTarget = nil
        currentAchieved = false
        checkedPeriodKey = nil
        statusText = nil
        failureGuidance = nil
        failureDiagnostic = nil
        save()
    }

    /// Back to the initial state, still off: the caller
    /// turns it on right away, asking for permission, so
    /// the activation day and segments come from the same
    /// path as the settings toggle.
    func resetSettings() {
        Self.clearInitialActivationPending()
        var next = HealthStepsState.initial
        next.awardedPeriodKeys = state.awardedPeriodKeys
        state = next
        currentSteps = nil
        currentTarget = nil
        currentAchieved = false
        checkedPeriodKey = nil
        statusText = nil
        failureGuidance = nil
        failureDiagnostic = nil
        save()
    }

    // MARK: Turning on / off

    /// Returns small messages for periods newly awarded.
    func setEnabled(_ on: Bool, points: RewardPointsStore, boundary: DayBoundary) async -> [String] {
        let today = boundary.logicalDate(for: Date())
        if !on {
            state.enabled = false
            state.disabledLogicalDay = today
            currentSteps = nil
            currentTarget = nil
            currentAchieved = false
            checkedPeriodKey = nil
            statusText = nil
            failureGuidance = nil
            failureDiagnostic = nil
            save()
            return []
        }

        guard await requestStepAuthorization() else { return [] }

        let sameDayReenable = state.disabledLogicalDay == today && state.activatedLogicalDay != nil
        if !sameDayReenable {
            // A fresh run records today as the activation day, but
            // judging still goes back 60 days, including days before
            // today and days while the integration was off. Segments
            // before today are kept, so past periods are judged with
            // the configuration that applied to them (the earliest
            // segment for days before the first activation).
            let previousSegment = segment(forPeriodStart: today)
            let wasEnabledThisWeek = state.lastEnabledLogicalDay.map {
                $0 >= Self.monday(of: today)
            } ?? false
            state.activatedLogicalDay = today
            state.segments.removeAll { $0.effectiveLogicalDay >= today }
            if wasEnabledThisWeek, let previousSegment,
               previousSegment.mode != state.mode || previousSegment.goal != state.goal {
                // The running week keeps its old configuration; the
                // change applies from next Monday.
                let nextMonday = Calendar.current.date(
                    byAdding: .day, value: 7, to: Self.monday(of: today)) ?? today
                state.segments.append(HealthStepsSegment(
                    effectiveLogicalDay: nextMonday, mode: state.mode, goal: state.goal))
            } else if previousSegment == nil || !wasEnabledThisWeek
                        || previousSegment?.mode != state.mode
                        || previousSegment?.goal != state.goal {
                state.segments.append(HealthStepsSegment(
                    effectiveLogicalDay: today, mode: state.mode, goal: state.goal))
            }
            state.segments.sort { $0.effectiveLogicalDay < $1.effectiveLogicalDay }
        }
        state.enabled = true
        state.disabledLogicalDay = nil
        state.lastEnabledLogicalDay = today
        save()
        return await check(points: points, boundary: boundary)
    }

    /// Explicitly asks for read permission again, then checks.
    /// Used from the settings button when steps cannot be read.
    func requestPermissionAndCheck(points: RewardPointsStore, boundary: DayBoundary) async -> [String] {
        if !state.enabled {
            return await setEnabled(true, points: points, boundary: boundary)
        }
        guard await requestStepAuthorization() else { return [] }
        return await check(points: points, boundary: boundary)
    }

    /// Requests read-only step authorization. On failure records a
    /// user-facing reason, next-step guidance and a small diagnostic
    /// (error domain/code/description) instead of failing silently.
    /// A missing HealthKit entitlement (for example when re-signing
    /// did not register the capability) surfaces here as an error
    /// without any permission sheet.
    private func requestStepAuthorization() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else {
            recordFailure(
                status: "この端末ではヘルスケアを使えません",
                guidance: "この端末では歩数連携を使えません。",
                diagnostic: "isHealthDataAvailable=false")
            return false
        }
        guard let stepType = HKObjectType.quantityType(forIdentifier: .stepCount) else {
            recordFailure(
                status: "歩数の種類を取得できませんでした",
                guidance: "アプリを再起動してもう一度試してください。",
                diagnostic: "stepCount quantity type unavailable")
            return false
        }
        do {
            // Read-only: only the step count is requested, and only
            // at the moment the user turns the integration on.
            try await healthStore.requestAuthorization(toShare: [], read: [stepType])
        } catch {
            let nsError = error as NSError
            recordFailure(
                status: "ヘルスケアの許可を求められませんでした",
                guidance: "許可画面が出なかった場合は、アプリの署名でヘルスケアが使える形になっていない可能性があります。SideStoreで更新し直してから、もう一度オンにしてください。それでも出ない場合は、下の診断表示を伝えてください。",
                diagnostic: "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
            return false
        }
        // Note: iOS never reveals whether read access was granted or
        // denied, so a denied permission only shows up later as
        // steps that cannot be read.
        failureGuidance = nil
        failureDiagnostic = nil
        return true
    }

    private func recordFailure(status: String, guidance: String, diagnostic: String) {
        statusText = status
        failureGuidance = guidance
        failureDiagnostic = diagnostic
    }

    // MARK: Configuration changes

    /// A change never applies to a period that has already started:
    /// with a daily period it applies from tomorrow, with a weekly
    /// period from next Monday.
    func updateConfig(mode newMode: HealthStepsMode, goal newGoal: Int, boundary: DayBoundary) {
        let goal = Self.normalisedGoal(newGoal)
        guard newMode != state.mode || goal != state.goal else { return }
        state.mode = newMode
        state.goal = goal

        let today = boundary.logicalDate(for: Date())
        guard let active = segment(forPeriodStart: today) else {
            // Never turned on yet: the selection simply applies
            // whenever it is turned on.
            save()
            return
        }
        // Drop any earlier waiting change; only the latest counts.
        state.segments.removeAll { $0.effectiveLogicalDay > today }
        if newMode != active.mode || goal != active.goal {
            let calendar = Calendar.current
            let effective: Date
            if active.mode == .daily && newMode == .daily {
                effective = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            } else {
                // Anything involving a weekly period starts on a
                // Monday, so daily and weekly points never overlap
                // in the same week.
                effective = calendar.date(byAdding: .day, value: 7, to: Self.monday(of: today)) ?? today
            }
            state.segments.append(HealthStepsSegment(
                effectiveLogicalDay: effective, mode: newMode, goal: goal))
            state.segments.sort { $0.effectiveLogicalDay < $1.effectiveLogicalDay }
        }
        save()
    }

    private func segment(forPeriodStart start: Date) -> HealthStepsSegment? {
        state.segments.last { $0.effectiveLogicalDay <= start }
    }

    static func monday(of logicalDay: Date) -> Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: logicalDay)
        // Weekday: 1 = Sunday ... 7 = Saturday. Monday is 2.
        let weekday = calendar.component(.weekday, from: day)
        let daysSinceMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysSinceMonday, to: day) ?? day
    }

    // MARK: Checking

    private struct Period {
        var startLogicalDay: Date
        var mode: HealthStepsMode
        var goal: Int
        var key: String { "\(mode.rawValue)|\(HealthStepsStore.dayKey(startLogicalDay))" }
        var target: Int { mode == .daily ? goal : goal * 7 }
    }

    private nonisolated static func dayKey(_ logicalDay: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: logicalDay)
    }

    /// How far back judging reaches: 60 days before today, whether
    /// or not the integration was on then. This is the only lower
    /// bound; the query start and the per-day counting both derive
    /// from the periods built here.
    private static let lookbackDays = 60

    private func periods(today: Date) -> [Period] {
        let calendar = Calendar.current
        let earliest = calendar.date(
            byAdding: .day, value: -Self.lookbackDays, to: today) ?? today
        var result: [Period] = []
        var cursor = earliest
        while cursor <= today {
            // Days before the first segment (before the integration
            // was first turned on) use that earliest segment; a state
            // with no segments at all uses the selected configuration.
            let segment = segment(forPeriodStart: cursor)
                ?? state.segments.first(where: { $0.effectiveLogicalDay > cursor })
                ?? HealthStepsSegment(
                    effectiveLogicalDay: earliest, mode: state.mode, goal: state.goal)
            if segment.mode == .daily {
                result.append(Period(startLogicalDay: cursor, mode: .daily, goal: segment.goal))
                cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor
            } else {
                let monday = Self.monday(of: cursor)
                result.append(Period(startLogicalDay: monday, mode: .weekly, goal: segment.goal))
                cursor = calendar.date(byAdding: .day, value: 7, to: monday) ?? cursor
            }
        }
        return result
    }

    /// Checks the current period and any unawarded past periods.
    /// Returns small messages for periods newly awarded.
    func check(points: RewardPointsStore, boundary: DayBoundary) async -> [String] {
        guard state.enabled else { return [] }
        if isChecking {
            rerunRequested = true
            return []
        }
        isChecking = true
        defer { isChecking = false }
        var messages: [String] = []
        repeat {
            rerunRequested = false
            messages += await performCheck(points: points, boundary: boundary)
        } while rerunRequested && state.enabled
        return messages
    }

    private func performCheck(points: RewardPointsStore, boundary: DayBoundary) async -> [String] {
        guard state.enabled else { return [] }
        // Another instance may have paid a period since this
        // store was created; the database ledger wins.
        state.awardedPeriodKeys = Array(
            Set(state.awardedPeriodKeys)
                .union(CoreDatabase.loadHealthAwards())).sorted()
        let calendar = Calendar.current
        let today = boundary.logicalDate(for: Date())
        let periods = periods(today: today)
        guard let first = periods.first, let current = periods.last else { return [] }

        // The first period's start is the query start. In weekly
        // mode that is the Monday of the week containing the day
        // 60 days ago, so a few extra days may be read.
        let queryStartDay = first.startLogicalDay
        let queryEndDay = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let buckets: [String: Int?]
        do {
            buckets = try await fetchDailySteps(
                fromLogicalDay: queryStartDay, toLogicalDay: queryEndDay, boundary: boundary)
        } catch {
            // Unavailable is not a failure: nothing is marked, and a
            // later check can still award the period.
            currentSteps = nil
            currentTarget = current.target
            currentMode = current.mode
            currentAchieved = state.awardedPeriodKeys.contains(current.key)
            checkedPeriodKey = current.key
            let nsError = error as NSError
            recordFailure(
                status: "歩数を取得できません",
                guidance: "許可が拒否されているか、歩数データがありません。設定アプリ→プライバシーとセキュリティ→ヘルスケアで、このアプリの歩数の読み取りがオンになっているか確認してください。",
                diagnostic: "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
            return []
        }

        var awardedMessages: [String] = []
        var awardedPointsTotal = 0
        var awarded = Set(state.awardedPeriodKeys)
        // Every period from 60 days ago through the current one is
        // judged here, oldest first, including days before the
        // integration was turned on and days while it was off. In
        // particular the first check after rollover (morning launch
        // / foreground) always judges yesterday in daily mode and
        // last week in weekly mode, even if the app was not opened
        // at all during that period. A period whose steps are not
        // readable yet stays unawarded and is judged again on the
        // next check, while it is still within the 60 days.
        for period in periods {
            let (steps, _) = steps(for: period, buckets: buckets, today: today)
            guard let steps, steps >= period.target, !awarded.contains(period.key) else { continue }
            // The points store also refuses a key it has already
            // paid, which covers backups restored in pieces.
            if points.award(key: "health|\(period.key)", points: period.mode.points) {
                awardedPointsTotal += period.mode.points
                let isCurrentPeriod = period.key == current.key
                let previousStart = calendar.date(
                    byAdding: .day, value: -period.mode.periodDays,
                    to: current.startLogicalDay)
                let isPreviousPeriod = period.startLogicalDay == previousStart
                switch (period.mode, isCurrentPeriod, isPreviousPeriod) {
                case (.daily, true, _):
                    awardedMessages.append("歩数目標達成！ +1ポイント")
                case (.daily, false, true):
                    awardedMessages.append("昨日の歩数目標達成！ +1ポイント")
                case (.daily, false, false):
                    awardedMessages.append("\(period.startLogicalDay.formatted(.dateTime.month().day()))の歩数目標達成！ +1ポイント")
                case (.weekly, true, _):
                    awardedMessages.append("今週の歩数目標達成！ +7ポイント")
                case (.weekly, false, true):
                    awardedMessages.append("先週の歩数目標達成！ +7ポイント")
                case (.weekly, false, false):
                    awardedMessages.append("\(period.startLogicalDay.formatted(.dateTime.month().day()))の週の歩数目標達成！ +7ポイント")
                }
            }
            awarded.insert(period.key)
        }
        // Several periods paid at once (for example the first check
        // after turning on, which can pay the past 60 days) are
        // reported as one line instead of one line per period.
        let messages = awardedMessages.count > 1
            ? ["歩数の過去分で\(awardedPointsTotal)ポイント付きました"]
            : awardedMessages
        if awarded != Set(state.awardedPeriodKeys) {
            state.awardedPeriodKeys = awarded.sorted()
        }
        state.lastEnabledLogicalDay = today
        save()

        let (steps, hasUnavailableDay) = steps(
            for: current, buckets: buckets, today: today)
        currentSteps = steps
        currentTarget = current.target
        currentMode = current.mode
        currentAchieved = awarded.contains(current.key)
        checkedPeriodKey = current.key
        if currentAchieved {
            failureGuidance = nil
            failureDiagnostic = nil
            statusText = "達成済み（+\(current.mode.points)ポイント）"
        } else if steps == nil {
            recordFailure(
                status: "歩数を取得できません",
                guidance: "許可が拒否されているか、歩数データがありません。設定アプリ→プライバシーとセキュリティ→ヘルスケアで、このアプリの歩数の読み取りがオンになっているか確認してください。",
                diagnostic: "no step samples in current period")
        } else if let steps {
            failureGuidance = nil
            failureDiagnostic = nil
            statusText = hasUnavailableDay
                ? "あと\((current.target - steps).formatted())歩（取得できない日があります）"
                : "あと\((current.target - steps).formatted())歩"
        }
        return messages
    }

    /// Steps inside a period, counting every day of the period up
    /// to today, including days before the integration was turned
    /// on. Nil when no day in the period has any step data at all.
    private func steps(for period: Period, buckets: [String: Int?],
                       today: Date) -> (steps: Int?, hasUnavailableDay: Bool) {
        let calendar = Calendar.current
        var total = 0
        var sawData = false
        var hasUnavailableDay = false
        for offset in 0..<period.mode.periodDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: period.startLogicalDay),
                  day <= today else { continue }
            if let value = buckets[Self.dayKey(day)] ?? nil {
                total += value
                sawData = true
            } else {
                hasUnavailableDay = true
            }
        }
        return (sawData ? total : nil, hasUnavailableDay)
    }

    /// Daily step totals aligned to logical days: the collection
    /// anchor is the real moment a logical day begins, so the day
    /// boundary setting decides where one day ends and the next
    /// begins. A day with no samples maps to nil (unavailable),
    /// which is different from a day measured as zero.
    private func fetchDailySteps(fromLogicalDay startDay: Date, toLogicalDay endDay: Date,
                                 boundary: DayBoundary) async throws -> [String: Int?] {
        guard HKHealthStore.isHealthDataAvailable(),
              let stepType = HKObjectType.quantityType(forIdentifier: .stepCount) else {
            throw NSError(domain: "HealthSteps", code: 1)
        }
        let start = boundary.actualStart(ofLogicalDay: startDay)
        let end = boundary.actualStart(ofLogicalDay: endDay)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsCollectionQuery(
            quantityType: stepType,
            quantitySamplePredicate: predicate,
            options: .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1))
        return try await withCheckedThrowingContinuation { continuation in
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                var buckets: [String: Int?] = [:]
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    let day = boundary.logicalDate(for: statistics.startDate)
                    buckets[Self.dayKey(day)] = statistics.sumQuantity()
                        .map { Int($0.doubleValue(for: .count()).rounded()) }
                }
                continuation.resume(returning: buckets)
            }
            healthStore.execute(query)
        }
    }
}

// MARK: - Settings section

struct HealthStepsSettingsSection: View {
    @ObservedObject var store: HealthStepsStore
    @Binding var isExpanded: Bool
    var onToggle: (Bool) -> Void
    var onModeChange: (HealthStepsMode) -> Void
    var onGoalChange: (Int) -> Void
    var onRefresh: () -> Void
    var onPermission: () -> Void

    var body: some View {
        DisclosureGroup("ヘルスケア", isExpanded: $isExpanded) {
            Toggle("歩数でポイント", isOn: Binding(
                get: { store.enabled },
                set: { onToggle($0) }
            ))
            Picker("判定", selection: Binding(
                get: { store.mode },
                set: { onModeChange($0) }
            )) {
                ForEach(HealthStepsMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .tint(.primary)
            Stepper(value: Binding(
                get: { store.goal },
                set: { onGoalChange($0) }
            ), in: 2_000...20_000, step: 500) {
                HStack {
                    Text("1日の目標")
                    Spacer()
                    Text("\(store.goal.formatted())歩").foregroundStyle(.secondary)
                }
            }
            if store.enabled {
                HStack {
                    Text(store.currentMode == .daily ? "今日の歩数" : "今週の歩数")
                    Spacer()
                    if let steps = store.currentSteps, let target = store.currentTarget {
                        Text("\(steps.formatted()) / \(target.formatted())歩")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("取得できません").foregroundStyle(.secondary)
                    }
                }
                if let status = store.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(store.currentAchieved ? Color.green : Color.secondary)
                }
                if store.currentSteps == nil && !store.isChecking {
                    Button("ヘルスケアの許可を確認") { onPermission() }
                }
                failureTexts
            } else {
                SettingsExplanationView("歩数とポイント：許可後に読み取り、目標でポイントが付きます。オンにすると歩数の読み取り許可を求めます。日ごとは目標達成で1ポイント、週ごとは1週間の合計が目標×7歩以上で7ポイントです。")
                if let status = store.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }
                failureTexts
                if store.failureGuidance != nil {
                    Button("もう一度オンにする") { onPermission() }
                }
            }
            if let pending = store.pendingEffectiveDay {
                Text("変更は\(pending.formatted(.dateTime.month().day()))から適用されます")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: isExpanded) {
            if isExpanded { onRefresh() }
        }
    }

    @ViewBuilder
    private var failureTexts: some View {
        if let guidance = store.failureGuidance {
            Text(guidance)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let diagnostic = store.failureDiagnostic {
            Text("診断：\(diagnostic)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
