import AppIntents
import Foundation
import WidgetKit

private enum PocketLinkIntentData {
    static var items: [LinkItem] {
        guard let data = UserDefaults.standard.data(forKey: "pocketLink.items.v1"),
              let decoded = try? JSONDecoder().decode([LinkItem].self, from: data) else {
            return LinkStore.defaults
        }
        return decoded.filter { $0.isArchived != true }
    }

    static var tags: [String] {
        UserDefaults.standard.stringArray(forKey: "pocketLink.categories.v1") ?? []
    }

    /// Tags that count as today's targets, following the same badge
    /// scope the app's 「今日の残り」 list uses (weekday settings
    /// included, optional sites excluded by the caller).
    static var todayTargetTags: Set<String> {
        let defaults = UserDefaults.standard
        let logicalToday = DayBoundary.logicalDate(for: Date())
        let weekday = DayBoundary.weekday(for: Date())
        // Unified day selections (毎日／通常の日／休みの日／平日／土日／
        // 曜日指定) with the registered periods.
        if let raw = defaults.string(forKey: "pocketLink.badgeDaySelectionsByTag"),
           !raw.isEmpty,
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: DaySelection].self, from: data),
           !decoded.isEmpty {
            let overrides = DayPeriodStore.load(defaults: defaults)
            return Set(decoded.filter {
                $0.value.matches(logicalToday, overrides: overrides)
            }.keys)
        }
        if let raw = defaults.string(forKey: "pocketLink.badgeWeekdaysByTag"),
           !raw.isEmpty,
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: [Int]].self, from: data) {
            return Set(decoded.filter { $0.value.contains(weekday) }.keys)
        }
        var legacy: [String: String] = [:]
        if let raw = defaults.string(forKey: "pocketLink.badgeTargetsByWeekday"),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            legacy = decoded
        }
        let standard = defaults.string(forKey: "pocketLink.badgeTarget") ?? "すべて"
        let value = legacy[String(weekday)] ?? standard
        return value.isEmpty || value == "対象なし" ? [] : [value]
    }

    /// Titles still remaining today: unfinished sites in today's scope
    /// plus pending tasks. Reading the task store also generates any
    /// occurrences that became due while the app was closed.
    static func todayRemainingTitles() async -> [String] {
        let tags = todayTargetTags
        let siteTitles = items
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.isPinned != rhs.element.isPinned {
                    return lhs.element.isPinned && !rhs.element.isPinned
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
            .filter { item in
                !item.isOptionalSite
                    && !item.isDoneToday
                    && !item.isSkippedToday
                    && (tags.contains("すべて")
                        || (tags.contains("なし") && item.tagNames.isEmpty)
                        || !tags.isDisjoint(with: Set(item.tagNames)))
            }
            .map(\.title)
        let taskTitles = await MainActor.run { () -> [String] in
            let taskStore = TaskStore()
            return taskStore.targetCards()
                .filter { card in
                    card.isPending
                        && (tags.contains("すべて") || tags.contains(card.effective.tag))
                }
                .map(\.effective.text)
        }
        return siteTitles + taskTitles
    }

    static func notifyStoredDataChanged() {
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
    }

    static func enqueue(action: String, value: String) {
        let defaults = UserDefaults.standard
        defaults.set(action, forKey: "pocketLink.pendingIntentAction")
        defaults.set(value, forKey: "pocketLink.pendingIntentValue")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.pendingIntentAction"), object: nil)
    }
}

struct PocketLinkSiteEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "サイト")
    static var defaultQuery = PocketLinkSiteQuery()

    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct PocketLinkSiteQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PocketLinkSiteEntity] {
        PocketLinkIntentData.items
            .filter { identifiers.contains($0.id.uuidString) }
            .map { PocketLinkSiteEntity(id: $0.id.uuidString, title: $0.title) }
    }

    func entities(matching string: String) async throws -> [PocketLinkSiteEntity] {
        PocketLinkIntentData.items
            .filter { string.isEmpty || $0.title.localizedCaseInsensitiveContains(string) }
            .map { PocketLinkSiteEntity(id: $0.id.uuidString, title: $0.title) }
    }

    func suggestedEntities() async throws -> [PocketLinkSiteEntity] {
        PocketLinkIntentData.items.map { PocketLinkSiteEntity(id: $0.id.uuidString, title: $0.title) }
    }
}

struct PocketLinkTagEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "タグ")
    static var defaultQuery = PocketLinkTagQuery()

    var id: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)")
    }
}

struct PocketLinkTagQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PocketLinkTagEntity] {
        identifiers.map { PocketLinkTagEntity(id: $0) }
    }

    func entities(matching string: String) async throws -> [PocketLinkTagEntity] {
        PocketLinkIntentData.tags
            .filter { string.isEmpty || $0.localizedCaseInsensitiveContains(string) }
            .map { PocketLinkTagEntity(id: $0) }
    }

    func suggestedEntities() async throws -> [PocketLinkTagEntity] {
        PocketLinkIntentData.tags.map { PocketLinkTagEntity(id: $0) }
    }
}

struct OpenPocketLinkSiteIntent: AppIntent {
    static var title: LocalizedStringResource = "サイトを開く"
    static var description = IntentDescription("毎日ちょっとずつで指定したサイトを開きます。")
    static var openAppWhenRun = true

    @Parameter(title: "サイト")
    var site: PocketLinkSiteEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$site)を開く")
    }

    func perform() async throws -> some IntentResult {
        PocketLinkIntentData.enqueue(action: "openSite", value: site.id)
        return .result()
    }
}

struct OpenPocketLinkTagIntent: AppIntent {
    static var title: LocalizedStringResource = "タグの一覧を開く"
    static var description = IntentDescription("毎日ちょっとずつで指定したタグの一覧を開きます。")
    static var openAppWhenRun = true

    @Parameter(title: "タグ")
    var tag: PocketLinkTagEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$tag)の一覧を開く")
    }

    func perform() async throws -> some IntentResult {
        PocketLinkIntentData.enqueue(action: "openTag", value: tag.id)
        return .result()
    }
}

struct RefreshPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "全更新する"
    static var description = IntentDescription("毎日ちょっとずつを開いて、すべてまたは指定タグのサイトを最新確認します。")
    static var openAppWhenRun = true

    @Parameter(title: "タグ（空ならすべて）")
    var tag: PocketLinkTagEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$tag)を全更新する")
    }

    func perform() async throws -> some IntentResult {
        PocketLinkIntentData.enqueue(action: "refresh", value: tag?.id ?? "すべて")
        return .result()
    }
}

enum PocketLinkTaskDeadline: String, AppEnum {
    case none
    case endOfDay
    case time

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "期限")
    static var caseDisplayRepresentations: [PocketLinkTaskDeadline: DisplayRepresentation] = [
        .none: "なし",
        .endOfDay: "その日の終わり",
        .time: "その日の時刻"
    ]

    var kind: TaskDeadlineKind {
        switch self {
        case .none: return .none
        case .endOfDay: return .endOfDay
        case .time: return .time
        }
    }
}

enum PocketLinkTaskRepeat: String, AppEnum {
    case once
    case daily
    case normalDays
    case restDays
    case weekdays
    case weekends
    case weekly
    case monthly
    case yearly
    case everyDays
    case everyWeeks

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "繰り返し")
    static var caseDisplayRepresentations: [PocketLinkTaskRepeat: DisplayRepresentation] = [
        .once: "1回だけ",
        .daily: "毎日",
        .normalDays: "通常の日",
        .restDays: "休みの日",
        .weekdays: "平日（月〜金）",
        .weekends: "土日",
        .weekly: "曜日指定",
        .monthly: "毎月",
        .yearly: "毎年○月○日",
        .everyDays: "○日ごと",
        .everyWeeks: "○週間ごと"
    ]

    var kind: TaskRepeatKind {
        TaskRepeatKind(rawValue: rawValue) ?? .once
    }
}

struct AddPocketLinkTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "タスクを追加"
    static var description = IntentDescription("毎日ちょっとずつにタスクを追加します。普通のタスク追加と同じ項目をパラメータで指定できます。設定でショートカットからの追加を許可している場合だけ追加されます。")
    // The app opens so the confirmation screen (the ordinary task
    // editor) can be shown when that setting is on.
    static var openAppWhenRun = true

    @Parameter(title: "タスク名", requestValueDialog: "何を追加しますか？")
    var taskName: String

    @Parameter(title: "メモ")
    var memo: String?

    @Parameter(title: "目安（分）")
    var estimateMinutes: Int?

    @Parameter(title: "予定日（空なら今日）")
    var scheduledDate: Date?

    @Parameter(title: "タグ（空なら最初のタスクタグ）")
    var tag: PocketLinkTagEntity?

    @Parameter(title: "期限", default: .none)
    var deadline: PocketLinkTaskDeadline

    @Parameter(title: "期限の時刻（期限が「その日の時刻」のとき）")
    var deadlineTime: Date?

    @Parameter(title: "期限を過ぎたら自動で終了", default: false)
    var autoExpire: Bool

    @Parameter(title: "繰り返し", default: .once)
    var repeatKind: PocketLinkTaskRepeat

    @Parameter(title: "曜日（1=日曜〜7=土曜、曜日指定のとき）")
    var weekdays: [Int]?

    @Parameter(title: "毎月の日（毎月のとき）")
    var monthDay: Int?

    @Parameter(title: "間隔（○日ごと・○週間ごと・nか月ごと・n年ごとのとき）")
    var intervalValue: Int?

    @Parameter(title: "月（毎年○月○日のとき）")
    var yearMonth: Int?

    @Parameter(title: "通常の日でない場合（none／forward／backward）")
    var normalDayShift: String?

    @Parameter(title: "終了日")
    var endDate: Date?

    @Parameter(title: "開始時間（空なら開始時間なし）")
    var startTime: Date?

    @Parameter(title: "未完了が残っていたら次回分を作らない", default: true)
    var skipNextIfPending: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$taskName)をタスクに追加する") {
            \.$memo
            \.$estimateMinutes
            \.$scheduledDate
            \.$tag
            \.$deadline
            \.$deadlineTime
            \.$autoExpire
            \.$repeatKind
            \.$weekdays
            \.$monthDay
            \.$intervalValue
            \.$yearMonth
            \.$normalDayShift
            \.$endDate
            \.$startTime
            \.$skipNextIfPending
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let name = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .result(value: false, dialog: "タスク名を入力してください。")
        }
        // Permission off: ignore silently, like links.
        guard TaskAddPermission.shortcutAllowed else {
            return .result(value: false, dialog: "")
        }
        // Face ID lock on: authenticate before adding. Nothing is
        // added (and no confirmation is stored) when it fails.
        let authenticated = await AppLockGate.shared
            .authenticateForExternalAdd(
                reason: "ショートカットからタスクを追加します")
        guard authenticated else {
            return .result(value: false,
                           dialog: "認証できなかったため、追加しませんでした。")
        }
        var parameters = TaskAddParameters()
        parameters.title = name
        parameters.memo = memo ?? ""
        parameters.estimateMinutes = estimateMinutes
        parameters.scheduledDay = scheduledDate.map {
            DayBoundary.current.logicalDate(for: $0)
        }
        parameters.tag = tag?.id
        parameters.deadlineKind = deadline.kind
        if let deadlineTime {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: deadlineTime)
            parameters.deadlineHour = parts.hour
            parameters.deadlineMinute = parts.minute
        }
        parameters.autoExpire = autoExpire
        parameters.repeatKind = repeatKind.kind
        parameters.weekdays = weekdays ?? []
        parameters.monthDay = monthDay
        parameters.intervalValue = intervalValue ?? 1
        parameters.yearMonth = yearMonth
        if let normalDayShift,
           let shift = TaskNormalDayShift(rawValue: normalDayShift) {
            parameters.normalDayShift = shift
        }
        parameters.endDay = endDate.map {
            DayBoundary.current.logicalDate(for: $0)
        }
        if let startTime {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: startTime)
            parameters.startHour = parts.hour
            parameters.startMinute = parts.minute
        }
        parameters.skipNextIfPendingExists = skipNextIfPending

        if !TaskAddPermission.shortcutConfirmation {
            // At most 3 shortcut additions per minute; further
            // runs are ignored silently.
            guard TaskAddPermission.claimRateLimitSlot(source: "shortcut")
            else {
                return .result(value: false, dialog: "")
            }
        }
        if TaskAddPermission.shortcutConfirmation {
            // Hand the filled-in definition to the app, which shows
            // the ordinary task editor as the confirmation screen.
            guard let draft = TaskStore.draftDefinition(from: parameters) else {
                return .result(value: false, dialog: "タスク名を入力してください。")
            }
            TaskAddPermission.storePendingConfirmation(draft)
            NotificationCenter.default.post(
                name: Notification.Name("pocketLink.pendingTaskConfirmation"),
                object: nil
            )
            return .result(value: true, dialog: "確認画面を開きます。")
        }
        switch TaskStore.addTaskFromParameters(parameters) {
        case .added(let tag):
            PocketLinkIntentData.notifyStoredDataChanged()
            let whereText = tag.isEmpty ? "タグなし" : "\(tag)タグ"
            return .result(value: true, dialog: "「\(name)」を\(whereText)に追加しました。")
        case .notAllowed:
            return .result(value: false, dialog: "")
        case nil:
            return .result(value: false, dialog: "タスク名を入力してください。")
        }
    }
}

struct TodayRemainingPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "今日の残りを聞く"
    static var description = IntentDescription("毎日ちょっとずつの今日の残りが何件あるか答えます。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let titles = await PocketLinkIntentData.todayRemainingTitles()
        PocketLinkIntentData.notifyStoredDataChanged()
        guard !titles.isEmpty else {
            return .result(value: 0, dialog: "今日の残りはありません。")
        }
        let shown = titles.prefix(3).joined(separator: "、")
        let suffix = titles.count > 3 ? "など" : ""
        return .result(
            value: titles.count,
            dialog: "今日の残りは\(titles.count)件です。\(shown)\(suffix)です。"
        )
    }
}

struct DayRolloverPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "日替わり処理（裏）"
    static var description = IntentDescription("アプリを開かずに、ウィジェット／Watchで押した操作の反映、期限切れの終了、昨日の記録の保存、今日の繰り返しタスクの作成、天気タスクの確認、通知予約の作り直しをこの順に行います。通知設定で「日替わり処理で昨日分の通知を消す」がオンのときは、昨日までの未完了通知・リマインダー・ポモドーロ終了通知も消します。ロック中でも実行できます。バッジやウィジェットの更新は「ホーム画面を更新する（裏）」で別に行います。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await BackgroundDayRollover.run()
        PocketLinkIntentData.notifyStoredDataChanged()
        return .result()
    }
}

enum PocketLinkSiteCheckOrder: String, AppEnum {
    case oldestChecked
    case newestChecked
    case registered

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "処理順")
    static var caseDisplayRepresentations: [PocketLinkSiteCheckOrder: DisplayRepresentation] = [
        .oldestChecked: "最後に確認したのが古い順",
        .newestChecked: "最後に確認したのが新しい順",
        .registered: "登録順"
    ]

    var order: BackgroundSiteCheckOrder {
        switch self {
        case .oldestChecked: return .oldestChecked
        case .newestChecked: return .newestChecked
        case .registered: return .registered
        }
    }
}

struct BackgroundRefreshPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "サイトを全更新する（裏）"
    static var description = IntentDescription("アプリを開かずにサイトを最新確認します。ロック中でも実行できます。裏で動ける時間には限りがあるため、終わった分だけ保存され、何回か呼ぶと続きから進みます。Wi-Fi時のみ設定のサイトは、Wi-Fiでなければ飛ばします。")
    static var openAppWhenRun = false

    @Parameter(title: "タグ（空ならすべて）")
    var tag: PocketLinkTagEntity?

    @Parameter(title: "最後に確認してから何時間以上たったサイトを対象にする", default: 1)
    var minAgeHours: Int

    @Parameter(title: "処理順", default: .oldestChecked)
    var order: PocketLinkSiteCheckOrder

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$tag)を裏で全更新する") {
            \.$minAgeHours
            \.$order
        }
    }

    func perform() async throws -> some IntentResult {
        await BackgroundSiteChecker.run(
            tag: tag?.id,
            minAgeHours: minAgeHours,
            order: order.order)
        return .result()
    }
}

struct HomeScreenUpdatePocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "ホーム画面を更新する（裏）"
    static var description = IntentDescription("アプリを開かずに、ウィジェット／Watchで押した操作を反映してから、バッジ、ウィジェット、通知、Live Activity、Apple Watchを最新の状態に更新します。ロック中でも実行できます。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await BackgroundHomeUpdater.run()
        return .result()
    }
}

struct BackupPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "バックアップする（裏）"
    static var description = IntentDescription("アプリを開かずに、設定で選んだフォルダへバックアップを保存します。ロック中でも実行できます。設定で選んだ曜日だけ実行され、他の曜日は何もしません。保存先が未設定の場合も何もしません。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await BackupSettingsStore.shared.run(respectWeekday: true)
        return .result()
    }
}

struct StartPomodoroPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "ポモドーロを開始する（裏）"
    static var description = IntentDescription("アプリを開かずにポモドーロを開始します。ロック中でも実行できます。集中時間はアプリの設定に従います。既に動いている場合は何もしません。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        let state = PomodoroStore.loadState().effective()
        switch state.phase {
        case .idle, .awaitingFocus:
            _ = PomodoroStore.perform(action: "startFocus")
        case .awaitingBreak:
            // Continue with the next phase instead of doing nothing:
            // the focus session already finished.
            _ = PomodoroStore.perform(action: "startBreak")
        case .focus, .breakTime, .longBreak:
            // Already running (or paused): leave it alone.
            return .result()
        }
        // Wait for the Live Activity update so it is not lost when
        // this background process is stopped right after returning.
        await MainActor.run { WatchSyncManager.shared.publishPomodoroUpdate() }
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        WidgetCenter.shared.reloadAllTimelines()
        PocketLinkIntentData.notifyStoredDataChanged()
        return .result()
    }
}

struct EndPomodoroPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "ポモドーロを終了する（裏）"
    static var description = IntentDescription("アプリを開かずにポモドーロを終了します。ロック中でも実行できます。動いていない場合は何もしません。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        let state = PomodoroStore.loadState().effective()
        guard state.phase != .idle else {
            return .result()
        }
        _ = PomodoroStore.perform(action: "end")
        await MainActor.run { WatchSyncManager.shared.publishPomodoroUpdate() }
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        WidgetCenter.shared.reloadAllTimelines()
        PocketLinkIntentData.notifyStoredDataChanged()
        return .result()
    }
}

struct PocketLinkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenPocketLinkSiteIntent(),
            phrases: [
                "\(.applicationName)でサイトを開く",
                "\(.applicationName)のサイトを開く"
            ],
            shortTitle: "サイトを開く",
            systemImageName: "link"
        )
        AppShortcut(
            intent: OpenPocketLinkTagIntent(),
            phrases: [
                "\(.applicationName)でタグの一覧を開く",
                "\(.applicationName)のタグを開く"
            ],
            shortTitle: "タグ一覧",
            systemImageName: "tag"
        )
        AppShortcut(
            intent: RefreshPocketLinkIntent(),
            phrases: [
                "\(.applicationName)を全更新する",
                "\(.applicationName)で全更新する"
            ],
            shortTitle: "全更新",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: AddPocketLinkTaskIntent(),
            phrases: [
                "\(.applicationName)にタスクを追加",
                "\(.applicationName)でタスクを追加",
                "\(.applicationName)にタスクを追加して"
            ],
            shortTitle: "タスクを追加",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: TodayRemainingPocketLinkIntent(),
            phrases: [
                "\(.applicationName)で今日の残りを教えて",
                "\(.applicationName)の今日の残り",
                "\(.applicationName)で今日の残りは何件"
            ],
            shortTitle: "今日の残り",
            systemImageName: "pawprint.fill"
        )
        AppShortcut(
            intent: DayRolloverPocketLinkIntent(),
            phrases: [
                "\(.applicationName)の日替わり処理",
                "\(.applicationName)で日替わり処理"
            ],
            shortTitle: "日替わり処理（裏）",
            systemImageName: "calendar.badge.clock"
        )
        AppShortcut(
            intent: BackgroundRefreshPocketLinkIntent(),
            phrases: [
                "\(.applicationName)のサイトを裏で全更新する",
                "\(.applicationName)でサイトを裏で全更新する"
            ],
            shortTitle: "サイトを全更新する（裏）",
            systemImageName: "arrow.clockwise.circle"
        )
        AppShortcut(
            intent: HomeScreenUpdatePocketLinkIntent(),
            phrases: [
                "\(.applicationName)のホーム画面を更新する",
                "\(.applicationName)でホーム画面を更新する"
            ],
            shortTitle: "ホーム画面を更新する（裏）",
            systemImageName: "house"
        )
        AppShortcut(
            intent: StartPomodoroPocketLinkIntent(),
            phrases: [
                "\(.applicationName)のポモドーロを開始する",
                "\(.applicationName)でポモドーロを開始する"
            ],
            shortTitle: "ポモドーロを開始する（裏）",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: EndPomodoroPocketLinkIntent(),
            phrases: [
                "\(.applicationName)のポモドーロを終了する",
                "\(.applicationName)でポモドーロを終了する"
            ],
            shortTitle: "ポモドーロを終了する（裏）",
            systemImageName: "stop.circle"
        )
        // AppShortcutsProvider holds at most 10 shortcuts, so the
        // backup action is not listed here; it still appears in the
        // Shortcuts action list like the others.
    }
}
