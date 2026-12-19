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
        UserDefaults.standard.stringArray(forKey: "pocketLink.categories.v1") ?? ["勉強"]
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
    }
}
