import AppIntents
import Foundation
import WidgetKit

private enum PocketLinkIntentData {
    static var items: [LinkItem] {
        let data = CoreDatabase.loadLinkData()
        guard data.hasData else { return LinkStore.defaults }
        return data.items.filter { $0.isArchived != true }
    }

    static var tags: [String] {
        CoreDatabase.loadLinkData().categories
    }

    /// Tags that count as today's targets, following the same badge
    /// scope the app's 「今日の残り」 list uses (weekday settings
    /// included, optional sites excluded by the caller).
    static var todayTargetTags: BadgeTargetScope {
        // Same derivation the screen and background runs use.
        BackgroundBadgeTargets.tags(
            on: DayBoundary.logicalDate(for: Date()))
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
                    && (tags.includes(tags: item.tagNames))
            }
            .map(\.title)
        let taskTitles = await MainActor.run { () -> [String] in
            let taskStore = TaskStore()
            return taskStore.targetCards()
                .filter { card in
                    card.isRemainingToday
                        && tags.includes(tags: card.effective.tags)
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

/// One 過ごし方, offered by the Shortcuts action from
/// the same active-style list the in-app repeat
/// editor's choices are built from, 通常の日 and
/// 休みの日 included in the same form as added styles.
struct PocketLinkDayStyleEntity: AppEntity {
    static var typeDisplayRepresentation =
        TypeDisplayRepresentation(name: "過ごし方")
    static var defaultQuery = PocketLinkDayStyleQuery()

    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct PocketLinkDayStyleQuery: EntityStringQuery {
    func entities(
        for identifiers: [String]
    ) async throws -> [PocketLinkDayStyleEntity] {
        // A style deleted after a shortcut was made still
        // resolves by id, so the action can refuse it with
        // a message instead of failing to resolve.
        identifiers.compactMap { id in
            DayStyleStore.style(id: id).map {
                PocketLinkDayStyleEntity(
                    id: $0.id, title: $0.name)
            }
        }
    }

    func entities(
        matching string: String
    ) async throws -> [PocketLinkDayStyleEntity] {
        DayStyleStore.activeStyles()
            .filter {
                string.isEmpty
                    || $0.name.localizedCaseInsensitiveContains(
                        string)
            }
            .map {
                PocketLinkDayStyleEntity(
                    id: $0.id, title: $0.name)
            }
    }

    func suggestedEntities(
    ) async throws -> [PocketLinkDayStyleEntity] {
        DayStyleStore.activeStyles().map {
            PocketLinkDayStyleEntity(
                id: $0.id, title: $0.name)
        }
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

/// The repeat kinds of the Shortcuts action: the same
/// kinds, in the same order and wording, as the shared
/// repeat choices (`TaskRepeatOption`). The day-style
/// kinds name their 過ごし方 (通常の日 and 休みの日
/// included) through the separate 過ごし方 parameter,
/// because an AppEnum's cases are fixed while added
/// styles are registered by the user; together they
/// offer the same choices as the in-app editor. The
/// dedicated 通常の日 / 休みの日 cases stay so a
/// shortcut made before the unification still runs;
/// it creates the unified form, exactly as choosing
/// that style through the 過ごし方 parameter does.
enum PocketLinkTaskRepeat: String, AppEnum {
    case once
    case daily
    case normalDays
    case restDays
    case dayStyle
    case weekdays
    case weekends
    case weekly
    case monthly
    case monthlyWeekday
    case monthlyNormalDay
    case monthlyLastNormalDay
    case monthlyDayStyle
    case monthlyLastDayStyle
    case monthlyLastDay
    case yearly
    case everyDays
    case everyWeeks

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "繰り返し")
    static var caseDisplayRepresentations: [PocketLinkTaskRepeat: DisplayRepresentation] = [
        .once: "1回だけ",
        .daily: "毎日",
        .normalDays: "通常の日",
        .restDays: "休みの日",
        .dayStyle: "過ごし方",
        .weekdays: "平日（月〜金）",
        .weekends: "土日",
        .weekly: "曜日指定",
        .monthly: "毎月",
        .monthlyWeekday: "毎月第○曜日",
        .monthlyNormalDay: "通常の日の○日目",
        .monthlyLastNormalDay: "通常の日の最後の日",
        .monthlyDayStyle: "過ごし方の○日目",
        .monthlyLastDayStyle: "過ごし方の最後の日",
        .monthlyLastDay: "月末",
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

    @Parameter(title: "予定日（空なら日付なし）")
    var scheduledDate: Date?

    @Parameter(title: "タグ（空ならタグなし）")
    var tag: PocketLinkTagEntity?

    @Parameter(title: "期限", default: PocketLinkTaskDeadline.none)
    var deadline: PocketLinkTaskDeadline

    @Parameter(title: "期限の時刻（期限が「その日の時刻」のとき）")
    var deadlineTime: Date?

    @Parameter(title: "期限を過ぎたら自動で終了", default: false)
    var autoExpire: Bool

    @Parameter(title: "繰り返し", default: .once)
    var repeatKind: PocketLinkTaskRepeat

    @Parameter(title: "過ごし方（繰り返しが過ごし方のとき）")
    var dayStyle: PocketLinkDayStyleEntity?

    @Parameter(title: "曜日（1=日曜〜7=土曜、曜日指定・毎月第○曜日のとき）")
    var weekdays: [Int]?

    @Parameter(title: "日（毎月・毎月第○曜日・○日目・毎年のとき）")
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
            \.$dayStyle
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
        // A day-style repeat names one active 過ごし方,
        // checked against the same shared choices as the
        // editor and the import file.
        // Naming none, or one deleted since the shortcut
        // was made, adds nothing instead of saving a
        // repeat that lands on no day.
        if repeatKind.kind.isDayStyleKind {
            guard let dayStyle,
                  TaskRepeatOption.options().contains(
                    TaskRepeatOption(
                        kind: repeatKind.kind,
                        styleID: dayStyle.id, label: ""))
            else {
                return .result(
                    value: false,
                    dialog: "過ごし方を選んでください。")
            }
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
        // A shortcut made with a dedicated 通常の日 /
        // 休みの日 case creates the unified named-style
        // form, the same as naming that style here.
        let unified = repeatKind.kind.unified(
            styleID: repeatKind.kind.isDayStyleKind
                ? dayStyle?.id : nil)
        parameters.repeatKind = unified.kind
        parameters.repeatStyleID = unified.styleID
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
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "今日の残り")
        // Follow the locked widget display setting: titles are
        // never read out while they are hidden there, and the
        // hidden form does not even gather them.
        let display = AppLockStore.currentConfig()
            .effectiveWidgetDisplay
        if display == .hide {
            diagnostic.finish(counts: "ロック中")
            return .result(value: 0, dialog: "ロック中です。")
        }
        let titles = await PocketLinkIntentData.todayRemainingTitles()
        diagnostic.finish(counts: "件数=\(titles.count)")
        PocketLinkIntentData.notifyStoredDataChanged()
        guard !titles.isEmpty else {
            return .result(value: 0, dialog: "今日の残りはありません。")
        }
        if display == .countOnly {
            return .result(
                value: titles.count,
                dialog: "今日の残りは\(titles.count)件です。")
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
    static var description = IntentDescription("アプリを開かずに、ウィジェット／Watchで押した操作の反映、期限切れの終了、昨日の記録の保存、今日の繰り返しタスクの作成、天気の確認、通知予約の作り直しをこの順に行います。通知設定で「日替わり処理で昨日分の通知を消す」がオンのときは、昨日までの未完了通知・リマインダー・ポモドーロ終了通知も消します。ロック中でも実行できます。バッジやウィジェットの更新は「ホーム画面を更新する（裏）」で別に行います。")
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
    static var description = IntentDescription("アプリを開かずに、登録サイトの更新確認と先取りを行います。更新全体の制限時間の中で進められる分だけ進み、残りは次回の実行で続けます。ロック中でも実行できます。")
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
        await BackupSettingsStore.shared.run(
            respectWeekday: true, caller: .backgroundEntrance)
        return .result()
    }
}

struct StartPomodoroPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "ポモドーロを開始する（裏）"
    static var description = IntentDescription("アプリを開かずにポモドーロを開始します。ロック中でも実行できます。集中時間はアプリの設定に従います。既に動いている場合は何もしません。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "ポモドーロ開始")
        // Reconcile first: the stored phase may already have
        // auto-started into the next one while the app was
        // stopped, and every surface must see that before
        // deciding whether there is anything to start.
        let state = await PomodoroSyncCoordinator
            .reconcileAndWait(source: "ショートカット", forceSync: true)
            .state
        diagnostic.stage(
            "状態調整", counts: "段階=\(state.phase.rawValue)")
        switch state.phase {
        case .idle, .awaitingFocus:
            await PomodoroSyncCoordinator.performAndWait(
                action: "startFocus", source: "ショートカット")
            diagnostic.stage("開始", counts: "種類=集中")
        case .awaitingBreak:
            // Continue with the next phase instead of doing nothing:
            // the focus session already finished.
            await PomodoroSyncCoordinator.performAndWait(
                action: "startBreak", source: "ショートカット")
            diagnostic.stage("開始", counts: "種類=休憩")
        case .focus, .breakTime, .longBreak:
            // Already running (or paused): the reconciliation
            // above already synced every surface.
            diagnostic.skip(stage: "開始", reason: "実行中")
        }
        diagnostic.finish()
        PocketLinkIntentData.notifyStoredDataChanged()
        return .result()
    }
}

struct EndPomodoroPocketLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "ポモドーロを終了する（裏）"
    static var description = IntentDescription("アプリを開かずにポモドーロを終了します。ロック中でも実行できます。動いていない場合は何もしません。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "ポモドーロ終了")
        let state = await PomodoroSyncCoordinator
            .reconcileAndWait(source: "ショートカット", forceSync: true)
            .state
        diagnostic.stage(
            "状態調整", counts: "段階=\(state.phase.rawValue)")
        if state.phase != .idle {
            await PomodoroSyncCoordinator.performAndWait(
                action: "end", source: "ショートカット")
            diagnostic.stage("終了操作")
        } else {
            diagnostic.skip(stage: "終了操作", reason: "停止中")
        }
        diagnostic.finish()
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
