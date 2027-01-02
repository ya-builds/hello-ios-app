import Foundation

/// The one place that defines each user setting: its name,
/// storage key, initial value, choice order and whether it
/// travels in a backup. Saving (@AppStorage and the stores),
/// settings reset and backup export / restore all read this
/// list instead of restating keys and defaults, so the same
/// setting cannot drift between entrances.
///
/// Existing UserDefaults keys and values are unchanged: this
/// registry only names them. Settings that are deliberately
/// separate keep separate entries (for example the link /
/// Shortcut confirmation screens start on, the share-sheet
/// one starts off, and their picker orders differ on
/// purpose); settings with the same meaning share one entry.
///
/// Structured settings (Pomodoro, novel mode, timeouts and
/// the like) are registered as groups: their fields and
/// defaults stay defined once by their owning type, and the
/// registry records the group, its storage key and its
/// backup / reset handling so they sit on the same base.
enum AppSettingID: String, CaseIterable {
    // Display / behaviour
    case displayMode, initialCategory, checkTiming, sortMode
    case startupMode, globalPageZoom
    case badgeDaySelectionsByTag, badgeCountMode
    case defaultTagsTask, defaultTagsSite, defaultTagsNovel
    case siteSettingsSort, swipeSwapped, hideEmptyTags
    case scheduleFreeTimeMinutes
    case dayBoundaryMinutes, autoLockPreventMinutes, dayPeriods
    case dayKindNotificationStarts, dayStyles
    // Permissions / share sheet / Face ID lock
    case linkTaskAddAllowed, linkTaskAddConfirmation
    case shortcutTaskAddAllowed, shortcutTaskAddConfirmation
    case shareSiteConfirmation
    case appLockEnabled, appLockDelayMinutes
    case appLockWidgetDisplay, appLockNotificationDisplay
    case appLockWatchHideTitles
    // Watch / widget defaults
    case watchScope, watchIncludeOptional
    case widgetTag, widgetScope, widgetIncludeOptional
    case widgetBackground, widgetShowCharacter
    case widgetShowRowBackground, widgetHomeActionMode
    case widgetLockActionMode, widgetFontSize, widgetTextColor
    case widgetPhotoSettings
    case liveActivityPhotoSettings, surfacePhotoMode
    // Done display / prefetch / future preview
    case moveDoneToBottom, hideDoneToday, doneDisplayMode
    case wifiPrefetch, futureRepeatPreviewEnabled
    case futureRepeatPreviewDays
    // Appearance / character
    case bearName, themeColor, bearAccessory, bearScarfColor
    case fontStyle, fontSizeMode, listFontSize, character
    case characterNames, characterDisplayMode
    case roomBackgroundMode, appearanceMode, showPhrase
    case showDoneProgress, showProgressBar
    case showTodayDecorations, showDonePraise
    case listOverdueColor, seenUnlockIDs, unseenUnlockIDs
    case customBackgroundEnabled, customBackgroundMode
    case customBackgroundScale, customBackgroundOffsetX
    case customBackgroundOffsetY, customBackgroundVersion
    // Notifications
    case notificationMaster, notificationSnoozeMinutes
    case clearYesterdayDeliveredNotifications
    case signingEnabled, signingHour, signingMinute
    case signingShortcutName
    case backupReminderEnabled, backupReminderDays
    case backupReminderHour, backupReminderMinute
    // Automatic backup
    case autoBackupGenerations, autoBackupWeekdays
    case autoBackupIncludeCookies
    case autoBackupCleanupAfterBackup
    case autoBackupSavedPagesFrequency
    case autoBackupSavedPagesEveryCount
    case pointsRecordRetentionDays, photoCacheLimitMB
    case diagnosticEnabled
    case backgroundDiagnosticEnabled
    case backgroundDiagnosticIncludeInBackup
    case pageDataBreakdownDiagnosticEnabled
    // Structured groups (fields owned by their types)
    case pomodoroSettings, novelSettings, healthSteps
    case weatherTasks, timeoutSettings, themeSettings
    case autoBackupSyncDestinations
}

enum AppSettingValue: Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    var boolValue: Bool {
        if case .bool(let value) = self { return value }
        return false
    }
    var intValue: Int {
        if case .int(let value) = self { return value }
        return 0
    }
    var doubleValue: Double {
        if case .double(let value) = self { return value }
        return 0
    }
    var stringValue: String {
        if case .string(let value) = self { return value }
        return ""
    }
}

struct AppSettingChoice: Equatable {
    /// Stored value as text ("true"/"false" for booleans,
    /// the raw value for strings, decimal for numbers).
    var value: String
    var label: String
}

enum AppSettingBackup: Equatable {
    /// Travels in the backup and is restored with its group.
    case included
    /// Travels, but is restored only when the user checks it
    /// on the restore screen (permissions, Face ID lock).
    case includedWhenChecked
    /// Device-local only; never in a backup file.
    case notIncluded
}

enum AppSettingReset: Equatable {
    /// Reset writes the initial value.
    case initialValue
    /// Reset writes this value instead of the initial value
    /// (the two differ only where existing installs must not
    /// change meaning, noted on the definition).
    case value(AppSettingValue)
    /// The owning store resets it (structured groups, photos
    /// with a version bump, the notification master).
    case owner
    /// Settings reset keeps the current value (records of
    /// what was already seen / unlocked, version counters).
    case keep
}

struct AppSettingDefinition: Identifiable, Equatable {
    var id: AppSettingID
    /// The one display name, used by the settings screen and
    /// by backup restore messages alike.
    var label: String
    /// Existing UserDefaults key. Nil for structured groups
    /// whose storage is owned elsewhere, and for the
    /// notification master (NotificationMasterStore).
    var defaultsKey: String?
    /// Value when nothing is stored yet. Nil for groups.
    var defaultValue: AppSettingValue?
    /// Fixed choices in display order. Empty when the choices
    /// are dynamic (tags) or owned by a catalogue (unlockable
    /// themes / characters / icons), which is then the one
    /// place that lists them.
    var choices: [AppSettingChoice] = []
    var backup: AppSettingBackup
    var reset: AppSettingReset = .initialValue
    var note: String?

    /// Key for @AppStorage; only primitive definitions use it.
    var storageKey: String { defaultsKey ?? id.rawValue }
    var defaultString: String { defaultValue?.stringValue ?? "" }
    var defaultBool: Bool { defaultValue?.boolValue ?? false }
    var defaultInt: Int { defaultValue?.intValue ?? 0 }
    var defaultDouble: Double { defaultValue?.doubleValue ?? 0 }

    /// Value a settings reset writes, when the registry
    /// itself writes it.
    var resetValue: AppSettingValue? {
        switch reset {
        case .initialValue: return defaultValue
        case .value(let value): return value
        case .owner, .keep: return nil
        }
    }
    var resetString: String { resetValue?.stringValue ?? defaultString }
    var resetBool: Bool { resetValue?.boolValue ?? defaultBool }
    var resetInt: Int { resetValue?.intValue ?? defaultInt }
    var resetDouble: Double { resetValue?.doubleValue ?? defaultDouble }
}

enum AppSettings {
    /// Definitions by ID, built once: @AppStorage keys and
    /// defaults are read on every screen rebuild, so looking
    /// them up must stay a dictionary hit, not a list scan.
    private static let definitionsByID: [AppSettingID: AppSettingDefinition] =
        Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, $0) })

    static func definition(_ id: AppSettingID) -> AppSettingDefinition {
        // The list below covers every case; the fallback only
        // keeps a future case from crashing before it is added.
        definitionsByID[id]
            ?? AppSettingDefinition(
                id: id, label: id.rawValue, defaultsKey: nil,
                defaultValue: nil, backup: .notIncluded,
                reset: .keep)
    }

    /// Fixed choices in display order, for pickers. Empty for
    /// dynamic choices (tags) and catalogue-owned choices.
    static func choices(_ id: AppSettingID) -> [AppSettingChoice] {
        definition(id).choices
    }

    /// Display name of one stored choice value, when the
    /// setting has fixed choices.
    static func choiceLabel(
        _ id: AppSettingID, value: String
    ) -> String? {
        choices(id).first { $0.value == value }?.label
    }

    static func label(_ id: AppSettingID) -> String {
        definition(id).label
    }

    static func key(_ id: AppSettingID) -> String {
        definition(id).storageKey
    }
    static func defaultString(_ id: AppSettingID) -> String {
        definition(id).defaultString
    }
    static func defaultBool(_ id: AppSettingID) -> Bool {
        definition(id).defaultBool
    }
    static func defaultInt(_ id: AppSettingID) -> Int {
        definition(id).defaultInt
    }
    static func defaultDouble(_ id: AppSettingID) -> Double {
        definition(id).defaultDouble
    }
    static func resetString(_ id: AppSettingID) -> String {
        definition(id).resetString
    }
    static func resetBool(_ id: AppSettingID) -> Bool {
        definition(id).resetBool
    }
    static func resetInt(_ id: AppSettingID) -> Int {
        definition(id).resetInt
    }
    static func resetDouble(_ id: AppSettingID) -> Double {
        definition(id).resetDouble
    }

    // MARK: Reading / writing primitive settings

    static func string(
        _ id: AppSettingID, defaults: UserDefaults = .standard
    ) -> String {
        let definition = definition(id)
        guard let key = definition.defaultsKey else {
            return definition.defaultString
        }
        return defaults.string(forKey: key) ?? definition.defaultString
    }

    static func bool(
        _ id: AppSettingID, defaults: UserDefaults = .standard
    ) -> Bool {
        let definition = definition(id)
        guard let key = definition.defaultsKey,
              defaults.object(forKey: key) != nil else {
            return definition.defaultBool
        }
        return defaults.bool(forKey: key)
    }

    static func int(
        _ id: AppSettingID, defaults: UserDefaults = .standard
    ) -> Int {
        let definition = definition(id)
        guard let key = definition.defaultsKey else {
            return definition.defaultInt
        }
        return defaults.object(forKey: key) as? Int
            ?? definition.defaultInt
    }

    static func double(
        _ id: AppSettingID, defaults: UserDefaults = .standard
    ) -> Double {
        let definition = definition(id)
        guard let key = definition.defaultsKey,
              defaults.object(forKey: key) != nil else {
            return definition.defaultDouble
        }
        return defaults.double(forKey: key)
    }

    /// Writes the new-install initial value of every
    /// primitive setting whose reset value differs from the
    /// value an existing install reads when nothing is
    /// stored. Only a genuine first launch calls this, and
    /// only for keys that are still missing, so an existing
    /// install that never touched the setting keeps the old
    /// meaning while a new install and a settings reset
    /// (which writes the same reset values) agree.
    static func seedNewInstallValues(
        defaults: UserDefaults = .standard
    ) {
        for definition in definitions {
            guard case .value(let value) = definition.reset,
                  let key = definition.defaultsKey,
                  defaults.object(forKey: key) == nil
            else { continue }
            set(value, for: definition.id, defaults: defaults)
        }
    }

    static func set(
        _ value: AppSettingValue, for id: AppSettingID,
        defaults: UserDefaults = .standard
    ) {
        guard let key = definition(id).defaultsKey else { return }
        switch value {
        case .bool(let value): defaults.set(value, forKey: key)
        case .int(let value): defaults.set(value, forKey: key)
        case .double(let value): defaults.set(value, forKey: key)
        case .string(let value): defaults.set(value, forKey: key)
        }
    }

    // MARK: Definitions

    private static func choice(
        _ value: String, _ label: String
    ) -> AppSettingChoice {
        AppSettingChoice(value: value, label: label)
    }

    private static let confirmationOnFirst: [AppSettingChoice] = [
        AppSettingChoice(value: "true", label: "確認画面あり"),
        AppSettingChoice(value: "false", label: "確認画面なし")
    ]
    private static let confirmationOffFirst: [AppSettingChoice] = [
        AppSettingChoice(value: "false", label: "確認画面なし"),
        AppSettingChoice(value: "true", label: "確認画面あり")
    ]
    private static let scopeChoices: [AppSettingChoice] = [
        AppSettingChoice(value: "all", label: "残り全部"),
        AppSettingChoice(value: "today", label: "今日の対象だけ")
    ]
    private static let widgetActionChoices: [AppSettingChoice] = [
        AppSettingChoice(value: "immediate", label: "即時"),
        AppSettingChoice(value: "displayOnly", label: "表示のみ")
    ]

    /// Split by category and joined: one 96-entry literal
    /// is more than the type checker will solve at once.
    static let definitions: [AppSettingDefinition] =
        displayDefinitions + permissionDefinitions
        + watchWidgetDefinitions + doneDisplayDefinitions
        + appearanceDefinitions + notificationDefinitions
        + backupDefinitions + structuredGroupDefinitions

    private static let displayDefinitions: [AppSettingDefinition] = [
        // Display / behaviour
        .init(id: .displayMode, label: "表示形式",
              defaultsKey: "pocketLink.displayMode",
              defaultValue: .string("list"),
              choices: [choice("list", "一覧"),
                        choice("card", "カード"),
                        choice("simple", "シンプル一覧"),
                        choice("schedule", "予定一覧"),
                        choice("bookshelf", "本棚1段"),
                        choice("bookshelf2", "本棚2段")],
              backup: .included,
              reset: .value(.string("simple")),
              note: "既存インストールで未保存は一覧。新規と初期化はシンプル一覧"),
        .init(id: .initialCategory, label: "最初に表示するタグ",
              defaultsKey: "pocketLink.initialCategory",
              defaultValue: .string("すべて"), backup: .included,
              note: "選択肢はタグ一覧"),
        .init(id: .checkTiming, label: "取得条件",
              defaultsKey: "pocketLink.checkTiming",
              defaultValue: .string("always"),
              choices: [choice("always", "常時"),
                        choice("wifiOnly", "Wi-Fi時のみ"),
                        choice("cache", "キャッシュ利用"),
                        choice("manual", "手動")],
              backup: .included,
              reset: .value(.string("wifiOnly")),
              note: "サイトごとの取得条件も同じ名前・選択肢。既存インストールで未保存は常時。新規と初期化はWi-Fi時のみ"),
        .init(id: .sortMode, label: "並び替え",
              defaultsKey: "pocketLink.sortMode",
              defaultValue: .string("near"),
              choices: [choice("near", "直近順"),
                        choice("nearUpdated", "直近順（更新日時）"),
                        choice("manual", "手動順"),
                        choice("recent", "最近開いた順"),
                        choice("oldestChecked", "更新が古い順"),
                        choice("name", "名前順"),
                        choice("added", "追加日順")],
              backup: .included),
        .init(id: .startupMode, label: "起動時",
              defaultsKey: "pocketLink.startupMode",
              defaultValue: .string("restore"),
              choices: [choice("list", "一覧＋前回サイトなし"),
                        choice("restore", "一覧＋前回サイトあり"),
                        choice("last", "最後に見たサイト")],
              backup: .included),
        .init(id: .globalPageZoom, label: "サイトの表示倍率",
              defaultsKey: "pocketLink.globalPageZoom",
              defaultValue: .double(1.0),
              choices: [choice("0.85", "小"),
                        choice("1.0", "標準"),
                        choice("1.15", "大"),
                        choice("1.3", "特大")],
              backup: .included),
        .init(id: .badgeDaySelectionsByTag, label: "タグごとの対象の日",
              defaultsKey: "pocketLink.badgeDaySelectionsByTag",
              defaultValue: .string(""), backup: .included,
              note: "空は対象なし。初期化でも空になる"),
        .init(id: .defaultTagsTask,
              label: "追加時の既定タグ（タスク）",
              defaultsKey: "pocketLink.defaultTags.task",
              defaultValue: .string(""), backup: .included,
              note: "空は未設定（今の初期値）。タグ名のJSON配列は定義済みで、空配列は「タグなし」の定義"),
        .init(id: .defaultTagsSite,
              label: "追加時の既定タグ（サイト）",
              defaultsKey: "pocketLink.defaultTags.site",
              defaultValue: .string(""), backup: .included,
              note: "空は未設定（今の初期値）。タグ名のJSON配列は定義済みで、空配列は「タグなし」の定義"),
        .init(id: .defaultTagsNovel,
              label: "追加時の既定タグ（小説サイト）",
              defaultsKey: "pocketLink.defaultTags.novel",
              defaultValue: .string(""), backup: .included,
              note: "空は未設定（今の初期値）。タグ名のJSON配列は定義済みで、空配列は「タグなし」の定義"),
        .init(id: .badgeCountMode, label: "バッジの数",
              defaultsKey: "pocketLink.badgeCountMode",
              defaultValue: .string("unopened"),
              choices: [choice("unopened", "今日開いていない数"),
                        choice("incomplete", "未完了の数"),
                        choice("none", "なし")],
              backup: .included,
              reset: .value(.string("incomplete")),
              note: "既存インストールで未保存は今日開いていない数。新規と初期化は未完了の数"),
        .init(id: .siteSettingsSort, label: "サイト設定の並び替え",
              defaultsKey: "pocketLink.siteSettingsSort",
              defaultValue: .string("name"),
              choices: [choice("name", "名前順"),
                        choice("added", "追加した順"),
                        choice("oldestChecked", "更新が古い順"),
                        choice("newestChecked", "更新が新しい順"),
                        choice("tag", "タグ順"),
                        choice("pinned", "ピン留めが先")],
              backup: .included),
        .init(id: .scheduleFreeTimeMinutes,
              label: "空き時間を表示する間隔",
              defaultsKey: "pocketLink.scheduleFreeTimeMinutes",
              defaultValue: .int(30), backup: .included,
              note: "予定一覧で、この分数以上の空きがあるところに空き時間の行を出す。1分以上"),
        .init(id: .swipeSwapped, label: "スワイプ左右を入れ替え",
              defaultsKey: "pocketLink.swipeSwapped",
              defaultValue: .bool(false), backup: .included),
        .init(id: .hideEmptyTags, label: "対象がないタグを隠す",
              defaultsKey: "pocketLink.hideEmptyTags",
              defaultValue: .bool(false), backup: .included,
              reset: .value(.bool(true)),
              note: "既存インストールで未保存はオフ。新規と初期化はオン"),
        .init(id: .dayBoundaryMinutes, label: "日替わり時刻",
              defaultsKey: "pocketLink.dayBoundaryMinutes",
              defaultValue: .int(0), backup: .included,
              reset: .value(.int(240)),
              note: "真夜中からの分。判定はDayBoundary。既存インストールで未保存は0:00。新規と初期化は4:00"),
        .init(id: .autoLockPreventMinutes,
              label: "自動ロックを止める時間",
              defaultsKey: "pocketLink.autoLockPreventMinutes",
              defaultValue: .int(0),
              choices: [choice("0", "止めない"),
                        choice("10", "10分"),
                        choice("15", "15分"),
                        choice("20", "20分"),
                        choice("25", "25分"),
                        choice("30", "30分"),
                        choice("35", "35分"),
                        choice("40", "40分"),
                        choice("45", "45分"),
                        choice("50", "50分"),
                        choice("55", "55分"),
                        choice("60", "60分")],
              backup: .included,
              note: "0は止めない。最後の操作から選んだ時間だけ画面の自動ロックを止める。Face IDロックとは別"),
        .init(id: .dayStyles, label: "過ごし方",
              defaultsKey: "pocketLink.dayStyles",
              defaultValue: nil,
              backup: .included, reset: .keep,
              note: "自分で作ったものなので初期化では消さない。DayStyleStoreが正。初期値は通常の日と休みの日だけ"),
        .init(id: .dayPeriods, label: "過ごし方の期間",
              defaultsKey: nil, defaultValue: nil,
              backup: .included, reset: .owner,
              note: "中心データ（SQLite）。DayPeriodStoreが正"),
        .init(id: .dayKindNotificationStarts,
              label: "過ごし方ごとの通知開始時刻",
              defaultsKey: "pocketLink.dayKindNotificationStarts",
              defaultValue: .string(""), backup: .included,
              note: "過ごし方（DayKindのrawValue）から真夜中からの分へのJSON。入っていない過ごし方は「いつも通り」。空は全部「いつも通り」。未完了通知だけをその時刻まで止める")

    ]

    private static let permissionDefinitions: [AppSettingDefinition] = [
        // Permissions / share sheet / Face ID lock.
        // The confirmation defaults and picker orders differ
        // on purpose: link / Shortcut additions start with a
        // confirmation screen (あり first), share-sheet site
        // additions start without one (なし first).
        .init(id: .linkTaskAddAllowed, label: "リンクからタスクを追加",
              defaultsKey: "pocketLink.taskAdd.linkAllowed",
              defaultValue: .bool(false),
              backup: .includedWhenChecked),
        .init(id: .linkTaskAddConfirmation, label: "リンク追加の確認画面",
              defaultsKey: "pocketLink.taskAdd.linkConfirmation",
              defaultValue: .bool(true),
              choices: confirmationOnFirst,
              backup: .includedWhenChecked,
              note: "初期値は確認画面あり。共有シートとは意図して違う"),
        .init(id: .shortcutTaskAddAllowed,
              label: "ショートカットからタスクを追加",
              defaultsKey: "pocketLink.taskAdd.shortcutAllowed",
              defaultValue: .bool(false),
              backup: .includedWhenChecked),
        .init(id: .shortcutTaskAddConfirmation,
              label: "ショートカット追加の確認画面",
              defaultsKey: "pocketLink.taskAdd.shortcutConfirmation",
              defaultValue: .bool(true),
              choices: confirmationOnFirst,
              backup: .includedWhenChecked,
              note: "初期値は確認画面あり。共有シートとは意図して違う"),
        .init(id: .shareSiteConfirmation,
              label: "共有シート追加の確認画面",
              defaultsKey: "pocketLink.shareSite.confirmation",
              defaultValue: .bool(false),
              choices: confirmationOffFirst, backup: .included,
              note: "初期値は確認画面なし。リンク・ショートカットとは意図して違う"),
        .init(id: .appLockEnabled, label: "Face IDロック",
              defaultsKey: "pocketLink.appLock.enabled",
              defaultValue: .bool(false),
              backup: .includedWhenChecked),
        .init(id: .appLockDelayMinutes, label: "ロックするタイミング",
              defaultsKey: "pocketLink.appLock.delayMinutes",
              defaultValue: .int(0),
              choices: [choice("0", "すぐ"), choice("1", "1分"),
                        choice("5", "5分")],
              backup: .includedWhenChecked),
        .init(id: .appLockWidgetDisplay, label: "ロック中のウィジェット",
              defaultsKey: "pocketLink.appLock.widgetDisplay",
              defaultValue: .string("show"),
              choices: [choice("show", "そのまま表示"),
                        choice("countOnly", "件数だけ表示"),
                        choice("hide", "内容を隠す")],
              backup: .includedWhenChecked,
              note: "Live Activityとショートカット「今日の残りを聞く」も同じ表示"),
        .init(id: .appLockNotificationDisplay, label: "ロック中の通知",
              defaultsKey: "pocketLink.appLock.notificationDisplay",
              defaultValue: .string("show"),
              choices: [choice("show", "そのまま表示"),
                        choice("hide", "内容を隠す")],
              backup: .includedWhenChecked),
        .init(id: .appLockWatchHideTitles,
              label: "ロック中はタイトルを隠す",
              defaultsKey: "pocketLink.appLock.watchHideTitles",
              defaultValue: .bool(false),
              backup: .includedWhenChecked)

    ]

    private static let watchWidgetDefinitions: [AppSettingDefinition] = [
        // Watch / widget defaults
        .init(id: .watchScope, label: "Apple Watchの表示範囲",
              defaultsKey: "pocketLink.watchScope",
              defaultValue: .string("all"), choices: scopeChoices,
              backup: .included,
              reset: .value(.string("today")),
              note: "既存インストールで未保存は残り全部。新規と初期化は今日の対象だけ"),
        .init(id: .watchIncludeOptional,
              label: "Apple Watchに任意サイトを含める",
              defaultsKey: "pocketLink.watchIncludeOptional",
              defaultValue: .bool(true), backup: .included,
              reset: .value(.bool(false)),
              note: "既存インストールで未保存はオン。新規と初期化はオフ"),
        .init(id: .widgetTag, label: "ウィジェットに表示するタグ",
              defaultsKey: "pocketLink.widgetTag",
              defaultValue: .string("すべて"), backup: .included,
              note: "選択肢はタグ一覧＋なし"),
        .init(id: .widgetScope, label: "ウィジェットの表示範囲",
              defaultsKey: "pocketLink.widgetScope",
              defaultValue: .string("all"), choices: scopeChoices,
              backup: .included,
              reset: .value(.string("today")),
              note: "既存インストールで未保存は残り全部。新規と初期化は今日の対象だけ"),
        .init(id: .widgetIncludeOptional,
              label: "ウィジェットに任意サイトを含める",
              defaultsKey: "pocketLink.widgetIncludeOptional",
              defaultValue: .bool(true), backup: .included,
              reset: .value(.bool(false)),
              note: "既存インストールで未保存はオン。新規と初期化はオフ"),
        .init(id: .widgetBackground, label: "ウィジェットの背景",
              defaultsKey: "pocketLink.widgetBackground",
              defaultValue: .string("seasonal"),
              choices: [choice("seasonal", "季節テーマ"),
                        choice("tag", "タグ色"),
                        choice("app", "アプリと合わせる"),
                        choice("photo", "写真"),
                        choice("simple", "シンプル")],
              backup: .included),
        .init(id: .widgetShowCharacter,
              label: "ウィジェットにキャラクターを表示",
              defaultsKey: "pocketLink.widgetShowCharacter",
              defaultValue: .bool(true), backup: .included),
        .init(id: .widgetShowRowBackground,
              label: "ウィジェットの行背景を表示",
              defaultsKey: "pocketLink.widgetShowRowBackground",
              defaultValue: .bool(true), backup: .included),
        .init(id: .widgetHomeActionMode, label: "ホーム画面の操作",
              defaultsKey: "pocketLink.widgetHomeActionMode",
              defaultValue: .string("immediate"),
              choices: widgetActionChoices, backup: .included),
        .init(id: .widgetLockActionMode, label: "ロック画面の操作",
              defaultsKey: "pocketLink.widgetLockActionMode",
              defaultValue: .string("displayOnly"),
              choices: widgetActionChoices, backup: .included,
              reset: .value(.string("immediate")),
              note: "既存インストールで未保存は表示のみ。新規と初期化は即時"),
        .init(id: .widgetFontSize, label: "ウィジェットの文字サイズ",
              defaultsKey: "pocketLink.widgetFontSize",
              defaultValue: .string("standard"),
              choices: [choice("small", "小"),
                        choice("standard", "標準"),
                        choice("large", "大"),
                        choice("extraLarge", "特大")],
              backup: .included),
        .init(id: .widgetTextColor, label: "ウィジェットの文字の色",
              defaultsKey: "pocketLink.widgetTextColor",
              defaultValue: .string("automatic"),
              choices: [choice("automatic", "自動（背景に合わせる）"),
                        choice("white", "白"),
                        choice("black", "黒")],
              backup: .included),
        .init(id: .widgetPhotoSettings,
              label: "ウィジェットの背景写真",
              defaultsKey: "pocketLink.widgetPhotoSettings",
              defaultValue: .string(""), backup: .included,
              reset: .owner,
              note: "SurfacePhotoSettingsのJSON。初期化は版を進める"),
        .init(id: .liveActivityPhotoSettings,
              label: "Live Activityの背景写真",
              defaultsKey: "pocketLink.liveActivityPhotoSettings",
              defaultValue: .string(""), backup: .included,
              reset: .owner,
              note: "SurfacePhotoSettingsのJSON。初期化は版を進める"),
        // Field of the two photo settings above; the app
        // background photo has its own entry because its
        // "fill" label differs on screen.
        .init(id: .surfacePhotoMode, label: "背景写真の表示範囲",
              defaultsKey: nil,
              defaultValue: .string("fill"),
              choices: [choice("fit", "全体表示"),
                        choice("fill", "いっぱい"),
                        choice("adjust", "位置と拡大率")],
              backup: .included, reset: .owner,
              note: "SurfacePhotoSettings.mode。写真設定の一部として保存・復元")

    ]

    private static let doneDisplayDefinitions: [AppSettingDefinition] = [
        // Done display / prefetch / future preview
        .init(id: .moveDoneToBottom, label: "済みを下へ移動",
              defaultsKey: "pocketLink.moveDoneToBottom",
              defaultValue: .bool(true), backup: .included,
              note: "旧設定。済み・また今度の表示が優先される"),
        .init(id: .hideDoneToday, label: "今日済みを隠す",
              defaultsKey: "pocketLink.hideDoneToday",
              defaultValue: .bool(false), backup: .included,
              note: "旧設定。済み・また今度の表示が優先される"),
        .init(id: .doneDisplayMode, label: "済み・また今度の表示",
              defaultsKey: "pocketLink.doneDisplayMode",
              defaultValue: .string(""),
              choices: [choice("stay", "そのまま"),
                        choice("bottom", "下へ移動"),
                        choice("hide", "今日は消す")],
              backup: .included,
              note: "空は旧設定（済みを下へ移動／今日済みを隠す）から導出"),
        .init(id: .wifiPrefetch, label: "自動更新・保存",
              defaultsKey: "pocketLink.wifiPrefetch",
              defaultValue: .bool(true), backup: .included),
        .init(id: .futureRepeatPreviewEnabled,
              label: "繰り返しの作成予定を表示",
              defaultsKey: "pocketLink.futureRepeatPreviewEnabled",
              defaultValue: .bool(false), backup: .included),
        .init(id: .futureRepeatPreviewDays,
              label: "繰り返しの作成予定の日数",
              defaultsKey: "pocketLink.futureRepeatPreviewDays",
              defaultValue: .int(7),
              choices: [choice("7", "7日"), choice("14", "14日"),
                        choice("30", "30日"), choice("60", "60日"),
                        choice("90", "90日"), choice("120", "120日"),
                        choice("180", "180日")],
              backup: .included,
              note: "選択肢外はFutureRepeatPreviewSettingsが初期値へ寄せる")

    ]

    private static let appearanceDefinitions: [AppSettingDefinition] = [
        // Appearance / character
        .init(id: .bearName, label: "キャラクターの名前",
              defaultsKey: "pocketLink.bearName",
              defaultValue: .string("くま"), backup: .included),
        .init(id: .themeColor, label: "アクセントカラー",
              defaultsKey: "pocketLink.themeColor",
              defaultValue: .string("teal"), backup: .included,
              note: "選択肢は解放カタログが正"),
        .init(id: .bearAccessory, label: "キャラクターの飾り",
              defaultsKey: "pocketLink.bearAccessory",
              defaultValue: .string("season"), backup: .included,
              note: "選択肢は解放カタログが正"),
        .init(id: .bearScarfColor, label: "マフラーの色",
              defaultsKey: "pocketLink.bearScarfColor",
              defaultValue: .string("theme"), backup: .included,
              note: "選択肢は解放カタログが正"),
        .init(id: .fontStyle, label: "フォント",
              defaultsKey: "pocketLink.fontStyle",
              defaultValue: .string("standard"), backup: .included,
              note: "選択肢は解放カタログが正。旧largeはアプリの文字サイズへ移行"),
        .init(id: .fontSizeMode, label: "旧アプリの文字サイズ",
              defaultsKey: "pocketLink.fontSizeMode",
              defaultValue: .string("app"),
              choices: [choice("app", "アプリの設定"),
                        choice("system", "iPhoneの設定に合わせる")],
              backup: .included,
              note: "旧設定。アプリの文字サイズが優先される"),
        .init(id: .listFontSize, label: "アプリの文字サイズ",
              defaultsKey: "pocketLink.listFontSize",
              defaultValue: .string(""),
              choices: [choice("standard", "標準"),
                        choice("large", "大きい"),
                        choice("system", "iPhoneの設定に合わせる")],
              backup: .included, reset: .value(.string("standard")),
              note: "空は旧設定から導出。初期化は標準"),
        .init(id: .character, label: "キャラクター",
              defaultsKey: "pocketLink.character",
              defaultValue: .string("bear"), backup: .included,
              note: "選択肢はCharacterCatalogが正"),
        .init(id: .characterNames, label: "キャラクターの名前（種類ごと）",
              defaultsKey: "pocketLink.characterNames",
              defaultValue: .string("{}"), backup: .included),
        .init(id: .characterDisplayMode, label: "背景での表示",
              defaultsKey: "pocketLink.characterDisplayMode",
              defaultValue: .string("large"),
              choices: [choice("large", "大きく表示"),
                        choice("small", "小さく表示"),
                        choice("hidden", "表示しない")],
              backup: .included),
        .init(id: .roomBackgroundMode, label: "部屋の背景",
              defaultsKey: "pocketLink.roomBackgroundMode",
              defaultValue: .string("strong"),
              choices: [choice("strong", "しっかり"),
                        choice("light", "うすく"),
                        choice("none", "なし")],
              backup: .included),
        .init(id: .appearanceMode, label: "明るさ",
              defaultsKey: "pocketLink.appearanceMode",
              defaultValue: .string("system"),
              choices: [choice("light", "明るい"),
                        choice("dark", "暗め"),
                        choice("system", "システムに合わせる")],
              backup: .included),
        .init(id: .showPhrase, label: "一言を表示",
              defaultsKey: "pocketLink.showPhrase",
              defaultValue: .bool(true), backup: .included),
        .init(id: .showDoneProgress, label: "済みの進捗を表示",
              defaultsKey: "pocketLink.showDoneProgress",
              defaultValue: .bool(true), backup: .included),
        .init(id: .showProgressBar, label: "バーを表示",
              defaultsKey: "pocketLink.showProgressBar",
              defaultValue: .bool(true), backup: .included),
        .init(id: .showTodayDecorations, label: "今日の飾りを表示",
              defaultsKey: "pocketLink.showTodayDecorations",
              defaultValue: .bool(true), backup: .included),
        .init(id: .showDonePraise, label: "済みにしたらほめる",
              defaultsKey: "pocketLink.showDonePraise",
              defaultValue: .bool(true), backup: .included),
        .init(id: .listOverdueColor, label: "一覧の超過の色",
              defaultsKey: "pocketLink.listOverdueColor",
              defaultValue: .string("lightRed"),
              choices: [choice("lightRed", "薄い赤"),
                        choice("red", "赤"),
                        choice("orange", "オレンジ"),
                        choice("none", "色なし")],
              backup: .included,
              note: "ロック画面・Dynamic Islandの超過の色とは別"),
        .init(id: .seenUnlockIDs, label: "解放のお知らせ（確認済み）",
              defaultsKey: "pocketLink.seenUnlockIDs",
              defaultValue: .string(""), backup: .included,
              reset: .keep),
        .init(id: .unseenUnlockIDs, label: "解放のお知らせ（未確認）",
              defaultsKey: "pocketLink.unseenUnlockIDs",
              defaultValue: .string(""), backup: .included,
              reset: .keep),
        .init(id: .customBackgroundEnabled, label: "背景画像の表示",
              defaultsKey: "pocketLink.customBackgroundEnabled",
              defaultValue: .bool(false), backup: .included),
        .init(id: .customBackgroundMode, label: "背景画像の表示方法",
              defaultsKey: "pocketLink.customBackgroundMode",
              defaultValue: .string("fill"),
              choices: [choice("fit", "全体表示"),
                        choice("fill", "画面いっぱい"),
                        choice("adjust", "位置と拡大率")],
              backup: .included),
        .init(id: .customBackgroundScale, label: "背景画像の拡大率",
              defaultsKey: "pocketLink.customBackgroundScale",
              defaultValue: .double(1.0), backup: .included),
        .init(id: .customBackgroundOffsetX, label: "背景画像の位置（横）",
              defaultsKey: "pocketLink.customBackgroundOffsetX",
              defaultValue: .double(0.0), backup: .included),
        .init(id: .customBackgroundOffsetY, label: "背景画像の位置（縦）",
              defaultsKey: "pocketLink.customBackgroundOffsetY",
              defaultValue: .double(0.0), backup: .included),
        .init(id: .customBackgroundVersion, label: "背景画像の版",
              defaultsKey: "pocketLink.customBackgroundVersion",
              defaultValue: .int(0), backup: .notIncluded,
              reset: .keep, note: "再描画用の版数。初期化で進める")

    ]

    private static let notificationDefinitions: [AppSettingDefinition] = [
        // Notifications. The master switch is the one value
        // every notification kind reads
        // (NotificationMasterStore); its initial value depends
        // on the entrance (fresh install / reset: on, existing
        // install: follows the notifications already had), so
        // the registry default is the fresh/reset value and
        // the owner applies the existing-install rule.
        .init(id: .notificationMaster, label: "通知",
              defaultsKey: NotificationMasterStore.key,
              defaultValue: .bool(true), backup: .included,
              reset: .owner,
              note: "未完了・リマインダー・ポモドーロ・時報共通の全体スイッチ（ポモドーロと時報のマナーモードでも鳴らす形だけはオフでも鳴る）"),
        .init(id: .notificationSnoozeMinutes, label: "あとで知らせる",
              defaultsKey: nil, defaultValue: .int(30),
              choices: [choice("15", "15分後"),
                        choice("30", "30分後"),
                        choice("60", "1時間後"),
                        choice("120", "2時間後")],
              backup: .included, reset: .owner,
              note: "未完了通知設定の中"),
        .init(id: .clearYesterdayDeliveredNotifications,
              label: "日替わり処理で昨日分の通知を消す",
              defaultsKey: nil, defaultValue: .bool(false),
              backup: .included, reset: .owner,
              note: "未完了通知設定の中"),
        .init(id: .signingEnabled, label: "署名通知",
              defaultsKey: "pocketLink.signingReminder.enabled",
              defaultValue: .bool(false), backup: .included,
              reset: .value(.bool(true)),
              note: "既存インストールで未保存はオフ。新規と初期化はオン"),
        .init(id: .signingHour, label: "署名通知の時刻（時）",
              defaultsKey: "pocketLink.signingReminder.hour",
              defaultValue: .int(20), backup: .included),
        .init(id: .signingMinute, label: "署名通知の時刻（分）",
              defaultsKey: "pocketLink.signingReminder.minute",
              defaultValue: .int(0), backup: .included),
        .init(id: .signingShortcutName, label: "署名更新ショートカット名",
              defaultsKey: "pocketLink.signingReminder.shortcutName",
              defaultValue: .string("SideStore更新"),
              backup: .included),
        .init(id: .backupReminderEnabled, label: "バックアップ通知",
              defaultsKey: "pocketLink.backupReminder.enabled",
              defaultValue: .bool(false), backup: .included,
              reset: .value(.bool(true)),
              note: "既存インストールで未保存はオフ。新規と初期化はオン"),
        .init(id: .backupReminderDays, label: "バックアップ通知の間隔",
              defaultsKey: "pocketLink.backupReminder.days",
              defaultValue: .int(30), backup: .included),
        .init(id: .backupReminderHour,
              label: "バックアップ通知の時刻（時）",
              defaultsKey: "pocketLink.backupReminder.hour",
              defaultValue: .int(20), backup: .included),
        .init(id: .backupReminderMinute,
              label: "バックアップ通知の時刻（分）",
              defaultsKey: "pocketLink.backupReminder.minute",
              defaultValue: .int(0), backup: .included)

    ]

    private static let backupDefinitions: [AppSettingDefinition] = [
        // Automatic backup. The destination folders travel
        // in the backup too; on restore each is only checked
        // for whether it can actually be opened on this
        // device, and an unopenable one returns to unset
        // with a notice instead of being created.
        .init(id: .autoBackupGenerations, label: "バックアップの世代数",
              defaultsKey: "pocketLink.autoBackup.generations",
              defaultValue: .int(7), backup: .included),
        .init(id: .autoBackupWeekdays, label: "自動バックアップの曜日",
              defaultsKey: "pocketLink.autoBackup.weekdays",
              defaultValue: nil, backup: .included,
              reset: .owner, note: "初期値は日曜だけ"),
        .init(id: .autoBackupIncludeCookies,
              label: "バックアップにCookieを含める",
              defaultsKey: "pocketLink.autoBackup.includeCookies",
              defaultValue: .bool(false), backup: .included),
        .init(id: .autoBackupCleanupAfterBackup,
              label: "バックアップ後に自動お掃除",
              defaultsKey: "pocketLink.autoBackup.cleanupAfterBackup",
              defaultValue: .bool(false), backup: .included),
        .init(id: .autoBackupSavedPagesFrequency,
              label: "保存ページを含める頻度",
              defaultsKey:
                "pocketLink.autoBackup.savedPagesFrequency",
              defaultValue: .string("never"),
              choices: [choice("never", "含めない"),
                        choice("everyTime", "毎回"),
                        choice("weekly", "週1回"),
                        choice("monthly", "月1回"),
                        choice("everyCount", "回数ごと")],
              backup: .included,
              note: "未設定は含めない。週は日曜始まり"),
        .init(id: .autoBackupSavedPagesEveryCount,
              label: "保存ページを含める回数間隔",
              defaultsKey:
                "pocketLink.autoBackup.savedPagesEveryCount",
              defaultValue: .int(7), backup: .included,
              note: "回数ごとのとき、何回に1回含めるか。2〜99回"),
        .init(id: .pointsRecordRetentionDays,
              label: "ポイント記録を残す日数",
              defaultsKey: "pocketLink.pointsRecordRetentionDays",
              defaultValue: .int(7),
              choices: [choice("7", "7日"), choice("14", "14日"),
                        choice("30", "30日"),
                        choice("0", "消さない")],
              backup: .included,
              note: "0は消さない。精算済みの付与記録だけが対象"),
        .init(id: .photoCacheLimitMB,
              label: "写真キャッシュの上限",
              defaultsKey: "pocketLink.photoCacheLimitMB",
              defaultValue: .int(16),
              choices: [choice("4", "4MB"),
                        choice("8", "8MB"),
                        choice("16", "16MB"),
                        choice("32", "32MB"),
                        choice("64", "64MB")],
              backup: .included,
              note: "タスクの写真と今日の一言の写真、それぞれのメモリ上の上限。未設定は16MB。写真ファイルやサイトの記録は消えない"),
        .init(id: .diagnosticEnabled,
              label: "診断を記録する",
              defaultsKey: "pocketLink.diagnostic.enabled",
              defaultValue: .bool(true), backup: .included,
              note: "既定値はオン。オフではサイト・保存ページ／ポモドーロ・Live Activity／裏処理とも新しい記録を取らない。既存の記録は消えない"),
        .init(id: .backgroundDiagnosticEnabled,
              label: "裏処理の診断を記録する",
              defaultsKey: "pocketLink.backgroundDiagnostic.enabled",
              defaultValue: .bool(true), backup: .included,
              note: "既定値はオン。オフでも既存の記録は消えない"),
        .init(id: .backgroundDiagnosticIncludeInBackup,
              label: "診断記録をバックアップに含める",
              defaultsKey:
                "pocketLink.backgroundDiagnostic.includeInBackup",
              defaultValue: .bool(true), backup: .included,
              note: "既定値はオン。全体と裏処理の記録が両方オンのときだけ表示"),
        // Temporary measurement for the page-data
        // size investigation: off unless switched
        // on in the diagnostic section, and it
        // measures nothing while the overall
        // diagnostic switch is off. Whether it
        // travels in a backup and whether a
        // settings reset turns it off are not
        // decided yet (to be confirmed before the
        // build); until then it is not in a backup
        // and a reset leaves it as it is, which is
        // what the two fields below record.
        .init(id: .pageDataBreakdownDiagnosticEnabled,
              label: "ページデータの内訳を測る",
              defaultsKey:
                "pocketLink.diagnostic.pageDataBreakdown.enabled",
              defaultValue: .bool(false),
              backup: .notIncluded, reset: .keep,
              note: "既定値はオフ。今だけ使う計測。全体の診断がオフのときは測らない。初期化とバックアップの扱いは未決定")

    ]

    private static let structuredGroupDefinitions: [AppSettingDefinition] = [
        // Structured groups
        .init(id: .pomodoroSettings, label: "ポモドーロ設定",
              defaultsKey: "pomodoro.settings.v1",
              defaultValue: nil, backup: .included,
              reset: .owner,
              note: "PomodoroSettingsが項目と初期値の正。Live Activity設定含む"),
        .init(id: .novelSettings, label: "小説モード設定",
              defaultsKey: "pocketLink.novelSettings.v1",
              defaultValue: nil, backup: .included,
              reset: .owner, note: "NovelSettingsが項目と初期値の正"),
        .init(id: .healthSteps, label: "ヘルスケア設定",
              defaultsKey: "pocketLink.healthSteps.v1",
              defaultValue: nil, backup: .included,
              reset: .owner, note: "HealthStepsStateが項目と初期値の正。既存インストールで未保存は日ごと・5,000歩・オフ。新規と初期化は週ごと・1日2,000歩・オンで許可確認"),
        .init(id: .weatherTasks, label: "天気設定",
              defaultsKey: "pocketLink.weatherTasks.v1",
              defaultValue: nil, backup: .included,
              reset: .owner, note: "WeatherTaskStateが項目と初期値の正。既存インストールで未保存は現在地入り。新規と初期化は場所なし"),
        .init(id: .timeoutSettings, label: "タイムアウト設定",
              defaultsKey: "pocketLink.timeoutSettings.v1",
              defaultValue: nil, backup: .included,
              reset: .owner, note: "TimeoutSettingsが項目と初期値の正"),
        .init(id: .autoBackupSyncDestinations,
              label: "同期コピー先",
              defaultsKey:
                "pocketLink.autoBackup.syncDestinations.v1",
              defaultValue: nil, backup: .included,
              reset: .owner,
              note: "BackupSyncDestinationが項目と初期値の正。世代数0は本体と同じ、Wi-Fi時のみとオンオフの初期値はオン。名前は必須で重複不可"),
        .init(id: .themeSettings, label: "ポイント・テーマ",
              defaultsKey: "pocketLink.themeSettings.v1",
              defaultValue: nil, backup: .included,
              reset: .owner,
              note: "テーマ選択だけ初期化。ポイント・解放は消えない")
    ]

}


/// 追加時の既定タグ: the one place that decides the
/// tags a newly added task / site / novel site starts
/// with, shared by the add screens, the task-add link
/// and Shortcut, and the share sheet (through the
/// catalog the app publishes). Each kind is in one of
/// three states: unset (nothing stored; the initial
/// value each entrance had before this setting),
/// defined as no tags, or defined with tags. The
/// stored form is the setting's string: empty is
/// unset, otherwise a JSON array of tag names (an
/// empty array is the no-tags definition).
enum DefaultTagKind: String, CaseIterable {
    case task, site, novel

    var settingID: AppSettingID {
        switch self {
        case .task: return .defaultTagsTask
        case .site: return .defaultTagsSite
        case .novel: return .defaultTagsNovel
        }
    }

    var label: String {
        switch self {
        case .task: return "タスク"
        case .site: return "サイト（小説以外）"
        case .novel: return "小説サイト"
        }
    }
}

enum DefaultTags {
    /// The defined tags, or nil while unset. A stored
    /// value that does not read as a tag-name array is
    /// unset, so a broken value never invents tags.
    static func defined(
        _ kind: DefaultTagKind,
        defaults: UserDefaults = .standard
    ) -> [String]? {
        decode(AppSettings.string(kind.settingID,
                                  defaults: defaults))
    }

    static func decode(_ raw: String) -> [String]? {
        let text = raw.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              let data = text.data(using: .utf8),
              let names = try? JSONDecoder().decode(
                [String].self, from: data)
        else { return nil }
        return normalized(names)
    }

    static func encode(_ names: [String]?) -> String {
        guard let names else { return "" }
        let data = try? JSONEncoder().encode(
            normalized(names))
        return data.flatMap {
            String(data: $0, encoding: .utf8)
        } ?? "[]"
    }

    static func set(
        _ names: [String]?, for kind: DefaultTagKind,
        defaults: UserDefaults = .standard
    ) {
        AppSettings.set(.string(encode(names)),
                        for: kind.settingID,
                        defaults: defaults)
    }

    /// Trimmed, empties and the pseudo tags dropped,
    /// duplicates removed keeping the first.
    static func normalized(_ names: [String]) -> [String] {
        var result: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "すべて",
               trimmed != "なし",
               !result.contains(trimmed) {
                result.append(trimmed)
            }
        }
        return result
    }

    /// The tags a new entry of this kind starts with.
    /// Defined: the defined tags that still exist as
    /// this kind's tags, in tag-list order. Unset: the
    /// initial value from before this setting — no tag
    /// for a task, the first tag for a site (or
    /// `fallback` where the entrance had one, the site
    /// add screen's 「勉強」 when no tag exists yet).
    static func initialTags(
        _ kind: DefaultTagKind,
        available: [String],
        fallback: String? = nil,
        defaults: UserDefaults = .standard
    ) -> [String] {
        initialTags(defined: defined(kind,
                                      defaults: defaults),
                    kind: kind, available: available,
                    fallback: fallback)
    }

    /// The same decision from an already-read
    /// definition, for the share sheet, which receives
    /// the definition through the catalog instead of
    /// reading the setting.
    static func initialTags(
        defined: [String]?,
        kind: DefaultTagKind,
        available: [String],
        fallback: String? = nil
    ) -> [String] {
        if let defined {
            let wanted = Set(normalized(defined))
            return available.filter {
                wanted.contains($0)
            }
        }
        switch kind {
        case .task:
            return []
        case .site, .novel:
            if let first = available.first {
                return [first]
            }
            return fallback.map { [$0] } ?? []
        }
    }

    /// Whether any of the URLs belongs to a novel
    /// domain: an exact host match, or a subdomain of
    /// a registered domain — the same judgement
    /// `NovelSettings.registeredDomain` makes, kept
    /// here so the share extension judges like the
    /// app. The base page and the contents page both
    /// count, so a contents page whose first episode
    /// was not found still takes the novel defaults.
    static func isNovel(
        urlStrings: [String], domains: [String]
    ) -> Bool {
        let hosts = urlStrings.compactMap {
            URL(string: $0.trimmingCharacters(
                in: .whitespacesAndNewlines))?.host?
                .lowercased()
        }
        return hosts.contains { host in
            domains.contains { domain in
                let domain = domain.lowercased()
                return host == domain
                    || host.hasSuffix("." + domain)
            }
        }
    }

    static func siteKind(
        urlStrings: [String], domains: [String]
    ) -> DefaultTagKind {
        isNovel(urlStrings: urlStrings, domains: domains)
            ? .novel : .site
    }

    /// Follows a tag rename / merge in every
    /// definition that carries the old name. An unset
    /// kind stays unset.
    static func renameTag(
        _ old: String, to new: String,
        defaults: UserDefaults = .standard
    ) {
        for kind in DefaultTagKind.allCases {
            guard let defined = defined(
                kind, defaults: defaults),
                  defined.contains(old) else { continue }
            set(normalized(defined.map {
                $0 == old ? new : $0
            }), for: kind, defaults: defaults)
        }
    }

    /// Drops a tag from the definitions it no longer
    /// belongs to (deleted, or its kind changed away
    /// from those kinds). A definition left empty
    /// stays defined as no tags; it does not fall
    /// back to unset.
    static func removeTag(
        _ name: String,
        from kinds: [DefaultTagKind],
        defaults: UserDefaults = .standard
    ) {
        for kind in kinds {
            guard let defined = defined(
                kind, defaults: defaults),
                  defined.contains(name) else { continue }
            set(defined.filter { $0 != name },
                for: kind, defaults: defaults)
        }
    }
}
