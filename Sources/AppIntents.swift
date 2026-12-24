import AppIntents
import Foundation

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
                        && (tags.contains("すべて") || tags.contains(card.definition.tag))
                }
                .map(\.definition.text)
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

struct AddPocketLinkTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "タスクを追加"
    static var description = IntentDescription("毎日ちょっとずつの最初のタスクタグに、今日の1回だけのタスクを追加します。アプリを開かなくても追加できます。")
    static var openAppWhenRun = false

    @Parameter(title: "タスク名", requestValueDialog: "何を追加しますか？")
    var taskName: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$taskName)をタスクに追加する")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let name = taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .result(value: false, dialog: "タスク名を入力してください。")
        }
        switch TaskStore.addShortcutTask(title: name) {
        case .added(let tag):
            PocketLinkIntentData.notifyStoredDataChanged()
            return .result(value: true, dialog: "「\(name)」を\(tag)タグに追加しました。")
        case .alreadyExists(let tag):
            PocketLinkIntentData.notifyStoredDataChanged()
            return .result(value: false, dialog: "「\(name)」はすでに\(tag)タグの今日のタスクにあります。")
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
    }
}
