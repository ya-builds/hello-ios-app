import Foundation

// MARK: - Seasonal / event themes (shared by app and iPhone widget)

/// A cute seasonal or event theme. Colours are hex strings so this file
/// stays Foundation-only and can be compiled into every target
/// (iPhone app, iPhone widget, Watch app and Watch complication).
struct SeasonalThemeDefinition: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var symbol: String
    var isEvent: Bool
    /// Gradient colours, light first.
    var backgroundHex: [String]
    var accentHex: String
    var inkHex: String
    var decorationSymbols: [String]
    /// Event window as month*100+day, inclusive. Nil for seasons.
    var eventStart: Int?
    var eventEnd: Int?

    /// Vivid decoration colours. The ink colour alone disappeared
    /// into the darkened seasonal background, so decorations use
    /// saturated / white / gold colours that stay visible on both
    /// the pastel gradient and its dark-mode version.
    /// Plain themes (no theme / solid colours) carry no decoration
    /// symbols, so every surface can skip decorations for them.
    var isPlain: Bool { decorationSymbols.isEmpty }
    var isDarkPlain: Bool { ["plainBlack", "plainGray", "plainNavy", "plainDeepGreen"].contains(id) }
    /// Text colour on the theme background itself. `inkHex` stays
    /// dark for the pale cards drawn on top of the background.
    var onBackgroundHex: String { isDarkPlain ? "FFFFFF" : inkHex }

    /// Card colours derived from the theme, shared by the app and
    /// the widget so cards never stay a fixed dark navy (or fixed
    /// white) against a theme background they clash with.
    /// `darkAppearance` is the system appearance; plain dark/grey
    /// themes use dark cards either way, plain white always light,
    /// "テーマなし" follows the appearance, and seasonal / event
    /// themes use a pale tint of the theme background in light
    /// mode and a darkened theme tint in dark mode (matching
    /// their darkened background). The pale tint keeps the ink
    /// text readable while letting the row colour follow the
    /// chosen theme instead of staying white for every theme.
    func cardPaletteHex(darkAppearance: Bool)
        -> (background: String, text: String, secondary: String, isDark: Bool) {
        switch id {
        case SeasonalThemeCatalog.none.id:
            return darkAppearance
                ? ("1C1C1E", "FFFFFF", "D1D1D6", true)
                : ("FFFFFF", "1C1C1E", "48484A", false)
        case "plainWhite":
            return ("F2F2F7", "1C1C1E", "48484A", false)
        case "plainBlack":
            return ("2C2C2E", "FFFFFF", "D1D1D6", true)
        case "plainGray":
            return ("48484A", "FFFFFF", "E5E5EA", true)
        case "plainNavy":
            return ("2E4E78", "FFFFFF", "D6E4F5", true)
        case "plainLightBlue", "plainSakura", "plainMint",
             "plainLavender", "plainCream":
            // Pale tint of the plain background with the theme's
            // dark ink, so rows follow the theme colour in both
            // appearances (plain backgrounds are not darkened in
            // dark mode).
            return (Self.mixHex(backgroundHex.first ?? accentHex,
                                toward: "FFFFFF", amount: 0.45),
                    inkHex, accentHex, false)
        case "plainDeepGreen":
            return ("1F6B3E", "FFFFFF", "D8F0E0", true)
        default:
            if darkAppearance {
                return (Self.mixHex(backgroundHex.last ?? accentHex,
                                    toward: "000000", amount: 0.72),
                        "FFFFFF", "EDEDED", true)
            }
            return (Self.mixHex(backgroundHex.first ?? accentHex,
                                toward: "FFFFFF", amount: 0.45),
                    inkHex,
                    Self.mixHex(inkHex, toward: "FFFFFF", amount: 0.22), false)
        }
    }

    static func mixHex(_ hex: String, toward other: String, amount: Double) -> String {
        func components(_ value: String) -> (Double, Double, Double) {
            var number: UInt64 = 0
            Scanner(string: value).scanHexInt64(&number)
            return (Double((number >> 16) & 0xFF),
                    Double((number >> 8) & 0xFF),
                    Double(number & 0xFF))
        }
        let a = components(hex), b = components(other)
        let mixed = [a.0, a.1, a.2].enumerated().map { index, value in
            Int((value + ([b.0, b.1, b.2][index] - value) * amount).rounded())
        }
        return String(format: "%02X%02X%02X", mixed[0], mixed[1], mixed[2])
    }

    var decorationHexes: [String] {
        if isPlain { return [] }
        switch id {
        case "spring": return ["FFFFFF", "E75480", "3E9B4F", "FFC93C"]
        case "summer": return ["FFFFFF", "FFB800", "0B6FA4", "1E9E6A"]
        case "autumn": return ["C0392B", "FFC93C", "7A3B12", "FFFFFF"]
        case "winter": return ["FFFFFF", "FFC93C", "D6EEFF", "FF8FB2"]
        case "newYear": return ["D92B2B", "FFFFFF", "E8A812", "2E7D4F"]
        case "tanabata": return ["FFFFFF", "FFC93C", "FF8FB2", "9BE7FF"]
        case "halloween": return ["FF7A00", "FFC93C", "FFFFFF", "5B2A86"]
        case "christmas": return ["D92B2B", "FFFFFF", "FFC93C", "14532D"]
        case "comingOfAge": return ["FFFFFF", "FFC93C", "FF8FB2", "6D4C9F"]
        case "setsubun": return ["C0392B", "FFFFFF", "E8A812", "2E7D4F"]
        case "valentine": return ["D6336C", "FFFFFF", "FF8FB2", "8A4B2A"]
        case "hinamatsuri": return ["C94F7C", "FFFFFF", "FFC93C", "3E9B4F"]
        case "graduation": return ["FFFFFF", "FF8FB2", "2E4E78", "FFC93C"]
        case "entrance": return ["E75480", "FFFFFF", "FFC93C", "3E9B4F"]
        case "childrensDay": return ["E4572E", "FFFFFF", "2E7D4F", "FFC93C"]
        case "goldenWeek": return ["E07A2F", "FFFFFF", "3E9B4F", "FF8FB2"]
        case "mothersDay": return ["D94F6A", "FFFFFF", "FF8FB2", "3E9B4F"]
        case "fathersDay": return ["2E6DA4", "FFFFFF", "FFC93C", "3E9B4F"]
        case "marineDay": return ["FFFFFF", "FFC93C", "0B6FA4", "FF8FB2"]
        case "mountainDay": return ["FFFFFF", "2E7D4F", "FFC93C", "8A5A2B"]
        case "silverWeek": return ["B85C38", "FFFFFF", "FFC93C", "7A3B12"]
        default: return ["FFFFFF", accentHex, "FFC93C"]
        }
    }

    func isInEventPeriod(on date: Date) -> Bool {
        guard isEvent, let start = eventStart, let end = eventEnd else { return false }
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        let value = (parts.month ?? 1) * 100 + (parts.day ?? 1)
        if start <= end { return value >= start && value <= end }
        return value >= start || value <= end
    }
}

enum SeasonalThemeCatalog {
    // Plain options, selectable from the start without points.
    // Background pairs are unique so Live Activities can recover
    // the theme (and its lack of decorations) from the colours.
    static let none = SeasonalThemeDefinition(
        id: "none", title: "テーマなし", symbol: "circle.slash", isEvent: false,
        backgroundHex: ["F2F2F7", "F2F2F7"], accentHex: "636366", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainWhite = SeasonalThemeDefinition(
        id: "plainWhite", title: "白", symbol: "square.fill", isEvent: false,
        backgroundHex: ["FFFFFF", "FFFFFF"], accentHex: "48484A", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainBlack = SeasonalThemeDefinition(
        id: "plainBlack", title: "黒", symbol: "square.fill", isEvent: false,
        backgroundHex: ["111111", "111111"], accentHex: "AEAEB2", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainGray = SeasonalThemeDefinition(
        id: "plainGray", title: "グレー", symbol: "square.fill", isEvent: false,
        backgroundHex: ["8E8E93", "8E8E93"], accentHex: "48484A", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainNavy = SeasonalThemeDefinition(
        id: "plainNavy", title: "紺", symbol: "square.fill", isEvent: false,
        backgroundHex: ["1F3A5F", "1F3A5F"], accentHex: "7FB2E5", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainLightBlue = SeasonalThemeDefinition(
        id: "plainLightBlue", title: "水色", symbol: "square.fill", isEvent: false,
        backgroundHex: ["7FB2E5", "7FB2E5"], accentHex: "2E4E78", inkHex: "1F3A5F",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainDeepGreen = SeasonalThemeDefinition(
        id: "plainDeepGreen", title: "深緑", symbol: "square.fill", isEvent: false,
        backgroundHex: ["14532D", "14532D"], accentHex: "6FBF8A", inkHex: "1C1C1E",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainSakura = SeasonalThemeDefinition(
        id: "plainSakura", title: "さくら色", symbol: "square.fill", isEvent: false,
        backgroundHex: ["FCE7EE", "FCE7EE"], accentHex: "A84A68", inkHex: "6B3A2A",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainMint = SeasonalThemeDefinition(
        id: "plainMint", title: "ミント", symbol: "square.fill", isEvent: false,
        backgroundHex: ["BEE8D2", "BEE8D2"], accentHex: "256B4D", inkHex: "274435",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainLavender = SeasonalThemeDefinition(
        id: "plainLavender", title: "ラベンダー", symbol: "square.fill", isEvent: false,
        backgroundHex: ["DCD6F7", "DCD6F7"], accentHex: "6C5BB5", inkHex: "46304F",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)
    static let plainCream = SeasonalThemeDefinition(
        id: "plainCream", title: "クリーム", symbol: "square.fill", isEvent: false,
        backgroundHex: ["F7EBC8", "F7EBC8"], accentHex: "8A6520", inkHex: "5C3A21",
        decorationSymbols: [],
        eventStart: nil, eventEnd: nil)

    static let spring = SeasonalThemeDefinition(
        id: "spring", title: "春・さくら", symbol: "camera.macro", isEvent: false,
        backgroundHex: ["F8BBD0", "F48FB1"], accentHex: "F2789F", inkHex: "6B3A2A",
        decorationSymbols: ["camera.macro", "heart.fill", "sparkles", "leaf.fill"],
        eventStart: nil, eventEnd: nil)
    static let summer = SeasonalThemeDefinition(
        id: "summer", title: "夏・ひまわりと海", symbol: "sun.max.fill", isEvent: false,
        backgroundHex: ["A7E8E0", "6FD3D8"], accentHex: "1FA8B8", inkHex: "14505C",
        decorationSymbols: ["sun.max.fill", "drop.fill", "leaf.fill", "sparkles"],
        eventStart: nil, eventEnd: nil)
    static let autumn = SeasonalThemeDefinition(
        id: "autumn", title: "秋・紅葉とどんぐり", symbol: "leaf.fill", isEvent: false,
        backgroundHex: ["F5C98B", "EFA35C"], accentHex: "D97742", inkHex: "5C3A21",
        decorationSymbols: ["leaf.fill", "circle.fill", "sparkles", "heart.fill"],
        eventStart: nil, eventEnd: nil)
    static let winter = SeasonalThemeDefinition(
        id: "winter", title: "冬・雪と星", symbol: "snowflake", isEvent: false,
        backgroundHex: ["A9CDF2", "7FB2E5"], accentHex: "5B93D6", inkHex: "24425E",
        decorationSymbols: ["snowflake", "star.fill", "moon.fill", "sparkles"],
        eventStart: nil, eventEnd: nil)
    static let newYear = SeasonalThemeDefinition(
        id: "newYear", title: "お正月", symbol: "sunrise.fill", isEvent: true,
        backgroundHex: ["F7C8A0", "F2A65A"], accentHex: "D94F4F", inkHex: "5C3221",
        decorationSymbols: ["sunrise.fill", "sparkles", "star.fill", "heart.fill"],
        eventStart: 1228, eventEnd: 107)
    static let tanabata = SeasonalThemeDefinition(
        id: "tanabata", title: "七夕", symbol: "star.fill", isEvent: true,
        backgroundHex: ["AEBDF5", "8496E8"], accentHex: "5B6FD6", inkHex: "2C3560",
        decorationSymbols: ["star.fill", "sparkles", "moon.fill", "heart.fill"],
        eventStart: 701, eventEnd: 707)
    static let halloween = SeasonalThemeDefinition(
        id: "halloween", title: "ハロウィン", symbol: "moon.fill", isEvent: true,
        backgroundHex: ["E3B8E8", "B98BD6"], accentHex: "8A5BA6", inkHex: "46304F",
        decorationSymbols: ["moon.fill", "star.fill", "sparkles", "leaf.fill"],
        eventStart: 1024, eventEnd: 1031)
    static let christmas = SeasonalThemeDefinition(
        id: "christmas", title: "クリスマス", symbol: "gift.fill", isEvent: true,
        backgroundHex: ["A8D8B9", "6FBF8A"], accentHex: "C94F5E", inkHex: "274435",
        decorationSymbols: ["gift.fill", "snowflake", "star.fill", "sparkles"],
        eventStart: 1218, eventEnd: 1225)
    // Event windows are month/day ranges. Holidays that move by
    // year (second/third Monday or Sunday) use the full span of
    // dates they can fall on, so the window always covers the
    // day itself; Golden Week and Silver Week use the usual
    // holiday span. The events list below is in calendar order,
    // and `eventInPeriod` takes the first match, so a specific
    // day inside a longer span (Children's Day inside Golden
    // Week) is listed before the longer span and wins there.
    static let comingOfAge = SeasonalThemeDefinition(
        id: "comingOfAge", title: "成人の日", symbol: "sparkles", isEvent: true,
        backgroundHex: ["C9B8E8", "A78BDB"], accentHex: "6D4C9F", inkHex: "35224F",
        decorationSymbols: ["sparkles", "star.fill", "camera.macro", "heart.fill"],
        eventStart: 108, eventEnd: 114)
    static let setsubun = SeasonalThemeDefinition(
        id: "setsubun", title: "節分", symbol: "circle.fill", isEvent: true,
        backgroundHex: ["F5D6A0", "E8B86B"], accentHex: "C0392B", inkHex: "4A2E18",
        decorationSymbols: ["circle.fill", "sparkles", "leaf.fill", "star.fill"],
        eventStart: 201, eventEnd: 204)
    static let valentine = SeasonalThemeDefinition(
        id: "valentine", title: "バレンタインデー", symbol: "heart.fill", isEvent: true,
        backgroundHex: ["FBD3E0", "F7A8B8"], accentHex: "D6336C", inkHex: "5C2434",
        decorationSymbols: ["heart.fill", "sparkles", "gift.fill", "star.fill"],
        eventStart: 208, eventEnd: 214)
    static let hinamatsuri = SeasonalThemeDefinition(
        id: "hinamatsuri", title: "おひなさま", symbol: "camera.macro", isEvent: true,
        backgroundHex: ["F6D7E8", "EFA8C8"], accentHex: "C94F7C", inkHex: "5C2E3E",
        decorationSymbols: ["camera.macro", "heart.fill", "sparkles", "leaf.fill"],
        eventStart: 225, eventEnd: 303)
    static let graduation = SeasonalThemeDefinition(
        id: "graduation", title: "卒業", symbol: "graduationcap.fill", isEvent: true,
        backgroundHex: ["D6E4F5", "A9C6E8"], accentHex: "2E4E78", inkHex: "1F3A5F",
        decorationSymbols: ["graduationcap.fill", "camera.macro", "sparkles", "book.fill"],
        eventStart: 315, eventEnd: 331)
    static let entrance = SeasonalThemeDefinition(
        id: "entrance", title: "入学", symbol: "backpack.fill", isEvent: true,
        backgroundHex: ["FCE7EE", "F8BBD0"], accentHex: "E75480", inkHex: "6B3A2A",
        decorationSymbols: ["backpack.fill", "camera.macro", "sparkles", "pencil"],
        eventStart: 401, eventEnd: 410)
    static let childrensDay = SeasonalThemeDefinition(
        id: "childrensDay", title: "子供の日", symbol: "flag.fill", isEvent: true,
        backgroundHex: ["A8D8F0", "6FB7E8"], accentHex: "E4572E", inkHex: "1F3A5F",
        decorationSymbols: ["flag.fill", "wind", "star.fill", "sparkles"],
        eventStart: 503, eventEnd: 505)
    static let goldenWeek = SeasonalThemeDefinition(
        id: "goldenWeek", title: "ゴールデンウィーク", symbol: "sun.max.fill", isEvent: true,
        backgroundHex: ["FDE8A9", "F9C74F"], accentHex: "E07A2F", inkHex: "5C3A10",
        decorationSymbols: ["sun.max.fill", "sparkles", "leaf.fill", "heart.fill"],
        eventStart: 429, eventEnd: 506)
    static let mothersDay = SeasonalThemeDefinition(
        id: "mothersDay", title: "母の日", symbol: "heart.fill", isEvent: true,
        backgroundHex: ["FBDCE5", "F5A9BC"], accentHex: "D94F6A", inkHex: "5C2434",
        decorationSymbols: ["heart.fill", "camera.macro", "sparkles", "leaf.fill"],
        eventStart: 508, eventEnd: 514)
    static let fathersDay = SeasonalThemeDefinition(
        id: "fathersDay", title: "父の日", symbol: "heart.fill", isEvent: true,
        backgroundHex: ["C7DDF2", "8FB8DD"], accentHex: "2E6DA4", inkHex: "1F3A5F",
        decorationSymbols: ["heart.fill", "star.fill", "sparkles", "leaf.fill"],
        eventStart: 615, eventEnd: 621)
    static let marineDay = SeasonalThemeDefinition(
        id: "marineDay", title: "海の日", symbol: "drop.fill", isEvent: true,
        backgroundHex: ["A7E8E0", "4FC3D9"], accentHex: "0B6FA4", inkHex: "0F3D57",
        decorationSymbols: ["drop.fill", "sun.max.fill", "sparkles", "star.fill"],
        eventStart: 715, eventEnd: 721)
    static let mountainDay = SeasonalThemeDefinition(
        id: "mountainDay", title: "山の日", symbol: "mountain.2.fill", isEvent: true,
        backgroundHex: ["CDEAC0", "8FCB9B"], accentHex: "2E7D4F", inkHex: "1E4030",
        decorationSymbols: ["mountain.2.fill", "leaf.fill", "sun.max.fill", "sparkles"],
        eventStart: 808, eventEnd: 812)
    static let silverWeek = SeasonalThemeDefinition(
        id: "silverWeek", title: "シルバーウィーク", symbol: "leaf.fill", isEvent: true,
        backgroundHex: ["F2D5B8", "E8A87C"], accentHex: "B85C38", inkHex: "4F2E1F",
        decorationSymbols: ["leaf.fill", "moon.fill", "sparkles", "star.fill"],
        eventStart: 919, eventEnd: 923)

    static let plains: [SeasonalThemeDefinition] = [none, plainWhite, plainBlack, plainGray, plainNavy, plainLightBlue, plainDeepGreen, plainSakura, plainMint, plainLavender, plainCream]
    static let seasons: [SeasonalThemeDefinition] = [spring, summer, autumn, winter]
    // Calendar order; the first in-period event wins in auto
    // mode, so Children's Day (May 3-5) precedes Golden Week
    // (Apr 29-May 6) and shows during those three days.
    static let events: [SeasonalThemeDefinition] = [newYear, comingOfAge, setsubun, valentine, hinamatsuri, graduation, entrance, childrensDay, goldenWeek, mothersDay, fathersDay, tanabata, marineDay, mountainDay, silverWeek, halloween, christmas]
    static let all: [SeasonalThemeDefinition] = plains + seasons + events

    static func definition(id: String) -> SeasonalThemeDefinition {
        all.first { $0.id == id } ?? spring
    }

    /// Live Activity content states carry the theme's background
    /// colours but not its id; recover the theme from those colours
    /// so existing activities gain decorations without a state
    /// format change.
    static func definition(backgroundHex: [String]) -> SeasonalThemeDefinition {
        all.first { $0.backgroundHex == backgroundHex } ?? spring
    }

    static func seasonID(for date: Date) -> String {
        switch Calendar.current.component(.month, from: date) {
        case 3, 4, 5: return spring.id
        case 6, 7, 8: return summer.id
        case 9, 10, 11: return autumn.id
        default: return winter.id
        }
    }

    static func eventInPeriod(on date: Date) -> SeasonalThemeDefinition? {
        events.first { $0.isInEventPeriod(on: date) }
    }
}

// MARK: - iPhone widget snapshot

struct PhoneWidgetTag: Codable, Equatable, Identifiable {
    var name: String
    /// TagColor raw value, empty when unset.
    var colorRaw: String
    /// "normal" or "task".
    var kind: String
    var id: String { name }
}

struct PhoneWidgetEntry: Codable, Equatable, Identifiable {
    /// "site-<uuid>" or "task-<uuid>". For a future task occurrence that
    /// does not exist yet the id is "task-future-<definitionUUID>-<epoch>".
    var id: String
    var kind: String
    var title: String
    var memo: String
    var tags: [String]
    var isOptional: Bool
    /// Counts towards today's targets (badge scope, not optional).
    var isTodayTarget: Bool
    /// Optional site inside today's target scope (bonus).
    var isOptionalTodayScope: Bool
    var sortIndex: Int
    /// Start/estimate state for the start button. Optional so snapshots
    /// saved by older versions still decode.
    var startedAt: Date? = nil
    var estimateMinutes: Int? = nil
    var startTimeText: String? = nil
    /// Scheduled start / deadline moments for a task occurrence,
    /// so the widget extension can run the same remaining-task
    /// Live Activity selection as the app. Optional so snapshots
    /// saved by older versions still decode.
    var scheduledStartAt: Date? = nil
    var deadlineAt: Date? = nil
    /// Whether this entry appears under 「すべて」, as
    /// judged by the app (untagged, or at least one tag
    /// switched on for it). Optional so snapshots saved by
    /// older versions still decode; nil means included.
    var isIncludedInAll: Bool? = nil
    /// Whether 「明日にする」 may be offered for this entry.
    /// The app sets it (a dateless task has no day to move
    /// from, so it is false there); nil — an older snapshot,
    /// or a site, which never postpones — also hides the
    /// button. Only an explicit true shows it.
    var canPostponeToTomorrow: Bool? = nil
}

/// The one wording for the skip action and undoing it,
/// shared by every surface that offers it (list swipe and
/// long-press menus, task detail, sequence screen,
/// notifications, widget, Watch, Live Activity) so the
/// same operation cannot drift into different names.
/// Display wording only: the stored values and action
/// strings (`skip` / `undoSkip`, `skippedAt`, …) are
/// separate internal names and do not change.
enum SkipActionWording {
    /// Operation name: take today's target out for today
    /// only (「また今度」).
    static let title = "また今度"
    /// Operation name for putting it back into today's
    /// targets (「今やる」). It does not start the item.
    static let undoTitle = "今やる"
    /// Verb phrase for accessibility labels ("〜を<verb>").
    static let accessibilityVerb = "また今度にする"
    /// Message after the operation ("「○○」を<this>").
    static let feedbackText = "また今度にしました"
    /// Message after undoing it ("「○○」を<this>").
    static let undoFeedbackText = "今やるに戻しました"
    /// Decode-issue label for a site's skipped-at date.
    /// The restore grouping list reads this same constant,
    /// so the two cannot drift apart.
    static let siteSkippedAtLabel = "また今度にした日時"
    /// Decode-issue label for a day record's has-skipped.
    static let recordHasSkippedLabel = "また今度にしたかどうか"
    /// Decode-issue label for a day record's skipped count.
    static let recordSkippedCountLabel = "また今度の数"
    /// Decode-issue label for a task occurrence's
    /// skipped-at date.
    static let taskOccurrenceSkippedAtLabel =
        "タスク回のまた今度日時"

    static func title(isSkipped: Bool) -> String {
        isSkipped ? undoTitle : title
    }

    static func symbolName(isSkipped: Bool) -> String {
        isSkipped ? "arrow.uturn.backward" : "moon.fill"
    }
}

/// One action button on a widget row. The raw values are the
/// action strings queued for the app, so the button, its icon
/// and the queued operation cannot drift apart between the
/// home-screen widget, the lock-screen widget and the
/// settings preview.
enum PhoneWidgetRowAction: String, Equatable {
    case start, done, pause, skip, tomorrow

    var symbolName: String {
        switch self {
        case .start: return "play.circle"
        case .done: return "pawprint.fill"
        case .pause: return "pause.circle"
        case .skip: return "moon.fill"
        case .tomorrow: return "calendar.badge.plus"
        }
    }

    /// Verb phrase for accessibility labels ("〜を<verb>").
    var accessibilityVerb: String {
        switch self {
        case .start: return "開始する"
        case .done: return "済みにする"
        case .pause: return "一時停止する"
        case .skip: return SkipActionWording.accessibilityVerb
        case .tomorrow: return "明日にする"
        }
    }

    /// Message shown in the row's place after the tap, for the
    /// actions that leave the row (done / skip / tomorrow).
    var feedbackText: String? {
        switch self {
        case .done: return "済みにしました"
        case .skip: return SkipActionWording.feedbackText
        case .tomorrow: return "明日にしました"
        case .start, .pause: return nil
        }
    }

    /// The queued action that undoes this one, for the
    /// feedback row's undo button.
    var undoActionRaw: String? {
        switch self {
        case .done: return "undoDone"
        case .skip: return "undoSkip"
        case .tomorrow: return "undoTomorrow"
        case .start, .pause: return nil
        }
    }
}

/// The one extra action a widget may add beside 再生・済み
/// (and 一時停止), chosen in the widget's long-press
/// configuration. なし is the default.
enum PhoneWidgetAdditionalAction: String, Codable, Equatable, CaseIterable {
    case none, skip, tomorrow

    /// The button this choice puts on one row, if any. A site
    /// cannot be postponed, so 明日にする becomes
    /// また今度 there; なし stays なし for sites too.
    /// A task whose `canPostponeToTomorrow` is not true
    /// (dateless, or an older snapshot) gets no button
    /// instead of a substitute.
    func resolvedAction(for entry: PhoneWidgetEntry)
        -> PhoneWidgetRowAction? {
        resolvedAction(
            kind: entry.kind,
            canPostponeToTomorrow: entry.canPostponeToTomorrow)
    }

    /// Same judgement for surfaces whose row is not a widget
    /// snapshot entry (Live Activity rows): a site turns
    /// 明日にする into また今度, and a task that cannot
    /// be postponed (dateless, or unknown) gets no button.
    func resolvedAction(
        kind: String, canPostponeToTomorrow: Bool?
    ) -> PhoneWidgetRowAction? {
        switch self {
        case .none:
            return nil
        case .skip:
            return .skip
        case .tomorrow:
            if kind == "site" { return .skip }
            return canPostponeToTomorrow == true
                ? .tomorrow : nil
        }
    }
}

/// One slot in a widget row's action area: a button, or the
/// 「開始中」 label standing in the pause position.
enum PhoneWidgetRowSlot: Equatable {
    case action(PhoneWidgetRowAction)
    case startedLabel
}

/// The buttons one widget row shows, in display order
/// （再生・済み・一時停止・追加）. This is the single
/// judgement the home-screen rows, the lock-screen
/// rectangular rows and the settings preview share.
struct PhoneWidgetRowButtons: Equatable {
    var slots: [PhoneWidgetRowSlot] = []
}

func phoneWidgetRowButtons(
    entry: PhoneWidgetEntry,
    started: Bool,
    displayOnly: Bool,
    showsPause: Bool,
    additional: PhoneWidgetAdditionalAction
) -> PhoneWidgetRowButtons {
    phoneWidgetRowButtons(
        kind: entry.kind,
        canPostponeToTomorrow: entry.canPostponeToTomorrow,
        started: started, displayOnly: displayOnly,
        showsPause: showsPause, additional: additional)
}

/// The same button judgement for Live Activity rows, whose
/// entry is not a widget snapshot entry. Order is always
/// 再生・済み・一時停止・追加; sites get no play/pause and a
/// started site shows 開始中 instead.
func phoneWidgetRowButtons(
    kind: String,
    canPostponeToTomorrow: Bool?,
    started: Bool,
    displayOnly: Bool,
    showsPause: Bool,
    additional: PhoneWidgetAdditionalAction
) -> PhoneWidgetRowButtons {
    // 表示のみ: no buttons at all; a started row still says so.
    guard !displayOnly else {
        return PhoneWidgetRowButtons(
            slots: started ? [.startedLabel] : [])
    }
    var slots: [PhoneWidgetRowSlot] = []
    // 再生 and 済み are always shown (outside 表示のみ).
    // Sites open from the row tap itself, so only tasks get
    // a start button; a started row has no play either.
    if !started, kind == "task" {
        slots.append(.action(.start))
    }
    slots.append(.action(.done))
    if started {
        if kind == "task", showsPause {
            slots.append(.action(.pause))
        } else {
            // Sites cannot be paused, and a task with the
            // pause button hidden still shows that it is
            // running, in the same position.
            slots.append(.startedLabel)
        }
    }
    if let extra = additional.resolvedAction(
        kind: kind,
        canPostponeToTomorrow: canPostponeToTomorrow) {
        slots.append(.action(extra))
    }
    return PhoneWidgetRowButtons(slots: slots)
}

extension PhoneWidgetEntry {
    /// 超過 judgement shared by the widget and its settings
    /// preview: a waiting entry is overdue past its scheduled
    /// start or deadline; a started entry is overdue only past
    /// its estimate end, matching its Live Activity. Without an
    /// estimate a started entry never takes the colour, even
    /// past a deadline. Sites follow the same rule.
    func isOverdue(startedAt effectiveStartedAt: Date?, now: Date) -> Bool {
        if let effectiveStartedAt {
            guard let estimateMinutes, estimateMinutes > 0 else {
                return false
            }
            return effectiveStartedAt.addingTimeInterval(
                TimeInterval(estimateMinutes * 60)) <= now
        }
        if let deadlineAt, deadlineAt <= now { return true }
        guard let scheduledStartAt else { return false }
        return scheduledStartAt <= now
    }

    /// Estimate end for a started entry, when it has one.
    func estimateEndsAt(startedAt effectiveStartedAt: Date?) -> Date? {
        guard let effectiveStartedAt, let estimateMinutes,
              estimateMinutes > 0 else { return nil }
        return effectiveStartedAt.addingTimeInterval(
            TimeInterval(estimateMinutes * 60))
    }

    /// Scheduled start as "9:00" (time only; there is no room
    /// for a date). Nil without a start time.
    func startTimeDisplayText(on day: Date) -> String? {
        guard let scheduledStartAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "H:mm"
        return formatter.string(from: scheduledStartAt)
    }
}

extension Array where Element == PhoneWidgetEntry {
    /// Widget order with 直近 first, using the same rule as the
    /// iPhone list's 直近順: started entries first in list
    /// order, then waiting tasks and waiting sites with a start
    /// time whose start/deadline is within the range (past
    /// times included) in priority-time order; everything else
    /// keeps its list order behind them. Sites without a start
    /// time are never near, and with the deadline priority they
    /// go behind entries that have a deadline.
    func nearOrdered(
        isStarted: (PhoneWidgetEntry) -> Bool,
        rangeMinutes: Int,
        priority: RemainingNearPriority,
        now: Date
    ) -> [PhoneWidgetEntry] {
        filter(isStarted) + NearOrdering.ordered(
            filter { !isStarted($0) },
            rangeMinutes: rangeMinutes,
            priority: priority,
            now: now,
            isCandidate: { entry in
                !isStarted(entry)
                    && (entry.kind != "site"
                        || entry.scheduledStartAt != nil)
            },
            scheduledStartAt: { $0.scheduledStartAt },
            deadlineAt: { $0.deadlineAt })
    }
}

/// Deep link to one task's screen, shared by the widget rows and
/// the Live Activities so every surface opens the same place.
/// Entry IDs are "task-<occurrenceUUID>"; sites have no direct
/// destination and return nil (the tap opens the list instead).
func taskDestinationURL(entryID: String) -> URL? {
    guard entryID.hasPrefix("task-"),
          !entryID.hasPrefix("task-future-") else { return nil }
    let id = String(entryID.dropFirst(5))
    guard UUID(uuidString: id) != nil else { return nil }
    return URL(string: "mainichi-chotto://task/\(id)")
}

struct PhoneWidgetDay: Codable, Equatable {
    /// Start of day of the logical day.
    var logicalDay: Date
    /// Real moment this logical day begins (rollover time).
    var validFrom: Date
    var entries: [PhoneWidgetEntry]
    /// Today's finished count and target total (the day-record
    /// definition), for the fixed-text %6 / %7 values. Only the
    /// current day carries them; optional so snapshots saved by
    /// older versions still decode.
    var doneCount: Int? = nil
    var targetCount: Int? = nil
}

/// Defaults chosen in the app. A widget's own long-press configuration
/// wins over these; "automatic" in the widget means "use these".
struct PhoneWidgetDefaults: Codable, Equatable {
    // Initial values are defined once in AppSettings.
    var tag: String = AppSettings.defaultString(.widgetTag)
    /// "all" or "today".
    var scope: String = AppSettings.defaultString(.widgetScope)
    var includeOptional: Bool = AppSettings.defaultBool(
        .widgetIncludeOptional)
    /// "tag", "seasonal", "app", "simple" or "photo".
    var background: String = AppSettings.defaultString(
        .widgetBackground)
    var showCharacter: Bool = AppSettings.defaultBool(
        .widgetShowCharacter)
    /// Optional so snapshots/backups saved by older versions decode;
    /// nil means the row background is shown.
    var showRowBackground: Bool? = nil
    /// "immediate" or "displayOnly".
    var homeActionMode: String = AppSettings.defaultString(
        .widgetHomeActionMode)
    var lockActionMode: String = AppSettings.defaultString(
        .widgetLockActionMode)
    /// Optional so snapshots/backups saved by older versions decode.
    var widgetPhoto: SurfacePhotoSettings? = nil
    var liveActivityPhoto: SurfacePhotoSettings? = nil
    /// "small", "standard", "large" or "extraLarge": the app-side
    /// default a widget follows when its own long-press
    /// configuration is set to follow the app.
    var fontSize: String = AppSettings.defaultString(.widgetFontSize)
    /// "automatic", "white" or "black", same role as `fontSize`.
    var textColor: String = AppSettings.defaultString(.widgetTextColor)

    /// The defaults a new install, a settings reset and a
    /// backup without widget defaults start from. The plain
    /// memberwise defaults above keep the old meaning for an
    /// existing install that never stored these settings
    /// (and for a widget shown before the app first ran).
    static var initial: PhoneWidgetDefaults {
        var defaults = PhoneWidgetDefaults()
        defaults.scope = AppSettings.resetString(.widgetScope)
        defaults.includeOptional = AppSettings.resetBool(
            .widgetIncludeOptional)
        defaults.lockActionMode = AppSettings.resetString(
            .widgetLockActionMode)
        return defaults
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension PhoneWidgetDefaults {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only. The optional fields
    /// are legitimately absent in older snapshots/backups, so
    /// their absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case tag, scope, includeOptional, background
            case showCharacter, showRowBackground
            case homeActionMode, lockActionMode
            case widgetPhoto, liveActivityPhoto
            case fontSize, textColor
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Missing fields in a backup return to the new
        // initial values; missing fields in an on-device
        // snapshot keep the old meaning.
        let restoringBackup = decoder.userInfo[
            .backupRestoreInitialValues] as? Bool == true
        tag = container.tolerant(
            String.self, forKey: .tag,
            default: AppSettings.defaultString(.widgetTag),
            label: AppSettings.label(.widgetTag))
        scope = container.tolerant(
            String.self, forKey: .scope,
            default: restoringBackup
                ? AppSettings.resetString(.widgetScope)
                : AppSettings.defaultString(.widgetScope),
            label: AppSettings.label(.widgetScope))
        includeOptional = container.tolerant(
            Bool.self, forKey: .includeOptional,
            default: restoringBackup
                ? AppSettings.resetBool(.widgetIncludeOptional)
                : AppSettings.defaultBool(.widgetIncludeOptional),
            label: AppSettings.label(.widgetIncludeOptional))
        background = container.tolerant(
            String.self, forKey: .background,
            default: AppSettings.defaultString(.widgetBackground),
            label: AppSettings.label(.widgetBackground))
        showCharacter = container.tolerant(
            Bool.self, forKey: .showCharacter,
            default: AppSettings.defaultBool(.widgetShowCharacter),
            label: AppSettings.label(.widgetShowCharacter))
        showRowBackground = container.tolerantOptional(
            Bool.self, forKey: .showRowBackground,
            label: AppSettings.label(.widgetShowRowBackground))
        homeActionMode = container.tolerant(
            String.self, forKey: .homeActionMode,
            default: AppSettings.defaultString(.widgetHomeActionMode),
            label: AppSettings.label(.widgetHomeActionMode))
        lockActionMode = container.tolerant(
            String.self, forKey: .lockActionMode,
            default: restoringBackup
                ? AppSettings.resetString(.widgetLockActionMode)
                : AppSettings.defaultString(.widgetLockActionMode),
            label: AppSettings.label(.widgetLockActionMode))
        widgetPhoto = container.tolerantOptional(
            SurfacePhotoSettings.self, forKey: .widgetPhoto,
            label: AppSettings.label(.widgetPhotoSettings))
        liveActivityPhoto = container.tolerantOptional(
            SurfacePhotoSettings.self, forKey: .liveActivityPhoto,
            label: AppSettings.label(.liveActivityPhotoSettings))
        fontSize = container.tolerant(
            String.self, forKey: .fontSize,
            default: AppSettings.defaultString(.widgetFontSize),
            label: AppSettings.label(.widgetFontSize))
        textColor = container.tolerant(
            String.self, forKey: .textColor,
            default: AppSettings.defaultString(.widgetTextColor),
            label: AppSettings.label(.widgetTextColor))
    }
}

/// Background-photo placement for one surface. Widget and Live
/// Activity photos are deliberately separate because their aspect
/// ratios differ; each keeps its own crop/position.
struct SurfacePhotoSettings: Codable, Equatable, Hashable {
    var enabled: Bool = false
    /// "fit", "fill" or "adjust" (same vocabulary as the app photo).
    var mode: String = AppSettings.defaultString(.surfacePhotoMode)
    var scale: Double = 1
    var offsetX: Double = 0
    var offsetY: Double = 0
    /// Bumped when the image file changes so renderers refresh.
    var version: Int = 0

    var normalized: SurfacePhotoSettings {
        SurfacePhotoSettings(
            enabled: enabled,
            mode: ["fit", "fill", "adjust"].contains(mode) ? mode : "fill",
            scale: min(max(scale, 0.5), 3),
            offsetX: min(max(offsetX, -1), 1),
            offsetY: min(max(offsetY, -1), 1),
            version: version
        )
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension SurfacePhotoSettings {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case enabled, mode, scale, offsetX, offsetY, version
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = container.tolerant(
            Bool.self, forKey: .enabled,
            default: false, label: "背景写真の有効状態")
        mode = container.tolerant(
            String.self, forKey: .mode,
            default: "fill", label: "背景写真の表示方法")
        scale = container.tolerant(
            Double.self, forKey: .scale,
            default: 1, label: "背景写真の拡大率")
        offsetX = container.tolerant(
            Double.self, forKey: .offsetX,
            default: 0, label: "背景写真の横位置")
        offsetY = container.tolerant(
            Double.self, forKey: .offsetY,
            default: 0, label: "背景写真の縦位置")
        version = container.tolerant(
            Int.self, forKey: .version,
            default: 0, label: "背景写真の版")
    }
}

enum SurfacePhotoKind: String, Codable, CaseIterable {
    case widget
    case liveActivity

    var fileName: String {
        switch self {
        case .widget: return "surface-widget-photo.jpg"
        case .liveActivity: return "surface-live-activity-photo.jpg"
        }
    }

    var settingsKey: String { "surfacePhoto.\(rawValue).settings.v1" }
}

/// Last HealthKit step result checked by the iPhone app. Widgets and
/// Watch complications only display this copy; they never query
/// HealthKit themselves, so showing steps adds no background work.
struct HealthStepsDisplaySnapshot: Codable, Equatable {
    var enabled: Bool
    /// "daily" or "weekly".
    var mode: String
    /// Steps in the current period, nil when unavailable.
    var steps: Int?
    /// Daily goal, or daily goal × 7 in weekly mode.
    var target: Int?
    var achieved: Bool
    /// Start of day of the logical day (daily) or Monday (weekly)
    /// this result belongs to.
    var periodStartLogicalDay: Date?
    var updatedAt: Date

    var isWeekly: Bool { mode == "weekly" }
    var remainingSteps: Int? {
        guard let steps, let target else { return nil }
        return max(0, target - steps)
    }
    var periodTitle: String { isWeekly ? "今週の歩数" : "今日の歩数" }

    /// Whether this copy still describes the period containing
    /// `date`, given the app's logical-day boundary. After rollover
    /// the surfaces say the app needs opening instead of presenting
    /// yesterday's steps as today's.
    func isCurrent(at date: Date, dayBoundaryMinutes: Int) -> Bool {
        guard enabled, let periodStartLogicalDay else { return false }
        let logicalToday = Self.logicalDay(for: date, dayBoundaryMinutes: dayBoundaryMinutes)
        let periodDays = isWeekly ? 7 : 1
        guard let periodEnd = Calendar.current.date(
            byAdding: .day, value: periodDays, to: periodStartLogicalDay) else { return false }
        return logicalToday >= periodStartLogicalDay && logicalToday < periodEnd
    }

    static func logicalDay(for date: Date, dayBoundaryMinutes: Int) -> Date {
        DayBoundary(minutes: dayBoundaryMinutes).logicalDate(for: date)
    }

    /// Real moment the next logical day begins after `date`.
    static func nextBoundary(after date: Date, dayBoundaryMinutes: Int) -> Date {
        DayBoundary(minutes: dayBoundaryMinutes).nextBoundary(after: date)
    }
}

/// Today's daily note (「今日の一言＋写真」) as shown by its widget.
/// The photo itself lives as a small JPEG in the App Group container
/// (DailyNoteWidgetPhotoStore); only its identity travels here, so
/// the snapshot stays light. `logicalDay` pins the note to its day:
/// after rollover the widget shows the empty guidance instead of
/// presenting yesterday's note as today's.
struct DailyNoteDisplaySnapshot: Codable, Equatable {
    /// Start of day of the logical day this note belongs to.
    var logicalDay: Date
    var memo: String
    /// App-local photo file name, nil when no photo. Used by the app
    /// to tell whether the shared copy is already up to date.
    var photoFileName: String?
    /// Small JPEG copy carried only in the Watch snapshot, where
    /// there is no shared file the complication can read. The phone
    /// widget reads DailyNoteWidgetPhotoStore instead and leaves
    /// this nil so its snapshot stays light.
    var photoData: Data? = nil

    var hasPhoto: Bool { photoFileName != nil }
    var isEmpty: Bool { memo.isEmpty && !hasPhoto }

    /// Whether this note still belongs to the logical day containing
    /// `date`. After rollover surfaces show the empty guidance
    /// instead of yesterday's note.
    func isCurrent(at date: Date, dayBoundaryMinutes: Int) -> Bool {
        logicalDay == HealthStepsDisplaySnapshot.logicalDay(
            for: date, dayBoundaryMinutes: dayBoundaryMinutes)
    }
}

struct PhoneWidgetSnapshot: Codable, Equatable {
    var generatedAt: Date
    var dayBoundaryMinutes: Int
    var tags: [PhoneWidgetTag]
    /// Today plus the next several logical days, so the widget can
    /// switch at the rollover time without the app being opened.
    var days: [PhoneWidgetDay]
    var defaults: PhoneWidgetDefaults
    var themeID: String
    /// Theme resolution inputs, so the widget can follow season/event
    /// changes at rollover without the app being opened.
    var themeMode: String
    var selectedThemeID: String
    var initialFreeThemeID: String
    var unlockedThemeIDs: [String]
    var specialBackgroundID: String
    var characterID: String
    var accessoryID: String
    var themeColorRaw: String
    var pointsBalance: Int
    /// Optional so snapshots saved by older versions still decode.
    var characterDisplayModeRaw: String? = nil
    /// Optional so snapshots saved by older versions still decode.
    var healthSteps: HealthStepsDisplaySnapshot? = nil
    /// Optional so snapshots saved by older versions still decode.
    var dailyNote: DailyNoteDisplaySnapshot? = nil
    /// Face ID lock widget display ("show" / "countOnly" / "hide"),
    /// already resolved against the lock on/off state. Optional so
    /// snapshots saved by older versions still decode; absent
    /// means everything shows.
    var appLockDisplayRaw: String? = nil
    /// Scarf colour id ("theme", "red", ...). Non-optional with
    /// a default; snapshots saved by older versions decode
    /// through the tolerant initializer below.
    var scarfColor: String = "theme"

    var appLockDisplay: AppLockWidgetDisplay {
        AppLockWidgetDisplay(rawValue: appLockDisplayRaw ?? "") ?? .show
    }

    func day(for date: Date) -> PhoneWidgetDay? {
        days.last { $0.validFrom <= date } ?? days.first
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension PhoneWidgetSnapshot {
    /// Tolerant decoding for `scarfColor` only: snapshots saved
    /// before it existed fall back to "theme". Every other field
    /// decodes exactly as the synthesized initializer did.
    init(from decoder: Decoder) throws {
        enum CodingKeys: String, CodingKey {
            case generatedAt, dayBoundaryMinutes, tags, days
            case defaults, themeID, themeMode, selectedThemeID
            case initialFreeThemeID, unlockedThemeIDs
            case specialBackgroundID, characterID, accessoryID
            case themeColorRaw, pointsBalance
            case characterDisplayModeRaw, healthSteps, dailyNote
            case appLockDisplayRaw, scarfColor
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        dayBoundaryMinutes = try container.decode(
            Int.self, forKey: .dayBoundaryMinutes)
        tags = try container.decode([PhoneWidgetTag].self, forKey: .tags)
        days = try container.decode([PhoneWidgetDay].self, forKey: .days)
        defaults = try container.decode(
            PhoneWidgetDefaults.self, forKey: .defaults)
        themeID = try container.decode(String.self, forKey: .themeID)
        themeMode = try container.decode(String.self, forKey: .themeMode)
        selectedThemeID = try container.decode(
            String.self, forKey: .selectedThemeID)
        initialFreeThemeID = try container.decode(
            String.self, forKey: .initialFreeThemeID)
        unlockedThemeIDs = try container.decode(
            [String].self, forKey: .unlockedThemeIDs)
        specialBackgroundID = try container.decode(
            String.self, forKey: .specialBackgroundID)
        characterID = try container.decode(String.self, forKey: .characterID)
        accessoryID = try container.decode(String.self, forKey: .accessoryID)
        themeColorRaw = try container.decode(
            String.self, forKey: .themeColorRaw)
        pointsBalance = try container.decode(Int.self, forKey: .pointsBalance)
        characterDisplayModeRaw = try container.decodeIfPresent(
            String.self, forKey: .characterDisplayModeRaw)
        healthSteps = try container.decodeIfPresent(
            HealthStepsDisplaySnapshot.self, forKey: .healthSteps)
        dailyNote = try container.decodeIfPresent(
            DailyNoteDisplaySnapshot.self, forKey: .dailyNote)
        appLockDisplayRaw = try container.decodeIfPresent(
            String.self, forKey: .appLockDisplayRaw)
        // Absent in older snapshots: legitimately missing, so
        // no missing-field record, just the "theme" default.
        scarfColor = container.tolerantOptional(
            String.self, forKey: .scarfColor,
            label: AppSettings.label(.bearScarfColor)) ?? "theme"
    }
}

struct PhoneWidgetAction: Codable, Equatable, Identifiable {
    var id: UUID
    var entryID: String
    /// "start", "pause", "done", "skip", "tomorrow",
    /// "undoDone", "undoSkip" or "undoTomorrow".
    var action: String
    /// Legacy: older versions pinned the logical day here. New
    /// actions record only the operation time; the side that
    /// processes the action derives the logical day from
    /// `createdAt` and the day-boundary setting at that moment,
    /// exactly once. Optional so old queued actions still decode.
    var logicalDay: Date? = nil
    var createdAt: Date
    /// For undo actions: the moment the entry had been started at
    /// before done/skip cleared it, so undo can restore it.
    /// Optional so actions saved by older versions still decode.
    var restoreStartedAt: Date? = nil
}

/// A done/skip/tomorrow taken in the home-screen widget, shown
/// in place of the row for a few seconds with an undo button.
/// Carries the row itself so the message stays (and undo stays
/// possible) even if the app applies the action and publishes
/// a snapshot without the entry in the meantime.
struct PhoneWidgetFeedback: Codable, Equatable, Identifiable {
    /// The id of the PhoneWidgetAction it can undo.
    var id: UUID
    /// "done", "skip" or "tomorrow".
    var action: String
    var logicalDay: Date
    var entry: PhoneWidgetEntry
    var createdAt: Date
    var expiresAt: Date
}

/// The one App Group shared by the iPhone app and its widget
/// extension. Availability is checked through the group container:
/// `UserDefaults(suiteName:)` alone can return an object even when
/// the signed profile does not actually grant the group (for example
/// SideStore's "Use Main Profile"), and writing to it would silently
/// land in a container the other process cannot see. When the group
/// is unavailable every store below reads empty and writes nothing,
/// so the failure is visible instead of splitting the data.
enum PhoneWidgetAppGroup {
    static var id: String {
        AppGroupResolver.id(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var isAvailable: Bool {
        AppGroupResolver.isAvailable(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var defaults: UserDefaults? {
        AppGroupResolver.defaults(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var containerURL: URL? {
        AppGroupResolver.containerURL(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var diagnosticText: String {
        isAvailable
            ? "ウィジェット共有: 使用できます（\(id)）"
            : "共有不可（\(id)）。署名プロファイルにApp Groupが含まれていない可能性があります。"
    }
}

/// Version diagnostic for Settings -> Data -> 診断: the app
/// version, the widget extensions installed inside this
/// app bundle, and the version of the extension process
/// that last actually ran (recorded by the extension
/// itself into the App Group from its timeline providers
/// and widget button intents). Live Activity button
/// intents run in the app process, so they are not used
/// as proof of the extension version. Nothing here is a
/// setting or part of a backup; the run record is
/// diagnostic state only and is not cleared with the log,
/// so it still shows which extension ran last.
enum WidgetExtensionRunDiagnostic {
    /// Compile-time marker proving this recording code is
    /// in the running extension binary, independent of the
    /// bundle version strings.
    static let compileMarker = "extRunDiag1"
    private static let key = "widgetExtension.lastRun.v1"

    private static func versionText(_ bundle: Bundle) -> String {
        let version = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "不明"
        let build = bundle.object(
            forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "不明"
        return "\(version)/build\(build)"
    }

    /// Called from the widget extension's timeline
    /// providers and widget button intents. A no-op in
    /// the app process, and nothing is recorded when the
    /// App Group is unavailable (that itself is shown by
    /// the missing record beside the installed version).
    static func recordExtensionRun(source: String) {
        guard Bundle.main.bundleURL.pathExtension == "appex",
              let defaults = PhoneWidgetAppGroup.defaults
        else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(versionText(Bundle.main))"
            + " marker=\(compileMarker)"
            + " AppGroup=\(PhoneWidgetAppGroup.isAvailable ? "あり" : "なし")"
            + " \(formatter.string(from: Date()))"
            + " 経路=\(source)"
        defaults.set(line, forKey: key)
    }

    /// Lines for the diagnostic section, app process only:
    /// app version, each installed PlugIns/*.appex with
    /// its version/build and bundle-id suffix, and the
    /// last extension run recorded above.
    static var summaryText: String {
        var lines = ["本体 \(versionText(Bundle.main))"]
        let plugIns = Bundle.main.bundleURL
            .appendingPathComponent("PlugIns")
        let urls = (try? FileManager.default
            .contentsOfDirectory(
                at: plugIns, includingPropertiesForKeys: nil))
            ?? []
        let extensions = urls
            .filter { $0.pathExtension == "appex" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if extensions.isEmpty {
            lines.append("インストール済み拡張 なし")
        }
        for url in extensions {
            guard let bundle = Bundle(url: url) else {
                lines.append(
                    "インストール済み拡張 \(url.lastPathComponent) 読めません")
                continue
            }
            let suffix = (bundle.bundleIdentifier ?? "")
                .split(separator: ".").last.map(String.init)
                ?? url.deletingPathExtension().lastPathComponent
            lines.append(
                "インストール済み拡張 \(suffix) \(versionText(bundle))")
        }
        let lastRun = PhoneWidgetAppGroup.defaults?
            .string(forKey: key)
        lines.append(
            "拡張が最後に動いた版 \(lastRun ?? "まだ記録なし")")
        return lines.joined(separator: "\n")
    }
}

/// Storage shared between the iPhone app and its widget extension.
enum PhoneWidgetStore {
    static var appGroupID: String { PhoneWidgetAppGroup.id }
    static var isAppGroupAvailable: Bool { PhoneWidgetAppGroup.isAvailable }

    private static let snapshotKey = "phoneWidget.snapshot.v1"
    private static let pendingActionsKey = "phoneWidget.pendingActions.v1"
    private static let actedKey = "phoneWidget.actedEntries.v1"
    private static let startedKey = "phoneWidget.startedEntries.v1"
    private static let feedbackKey = "phoneWidget.feedback.v1"
    private static let restoredKey = "phoneWidget.restoredEntries.v1"
    private static let processedActionIDsKey = "phoneWidget.processedActionIDs.v1"

    private static var defaults: UserDefaults? {
        PhoneWidgetAppGroup.defaults
    }

    // Snapshot

    static func loadSnapshot() -> PhoneWidgetSnapshot? {
        StoredJSON.load(
            PhoneWidgetSnapshot.self, key: snapshotKey,
            defaults: defaults)
    }

    /// Saves the snapshot unless its content (apart from
    /// `generatedAt`) is already the stored one. Returns
    /// whether anything the widget shows changed, so the
    /// caller only asks WidgetKit to reload then. The
    /// time-based pruning of optimistic widget state still
    /// runs either way, judged by the new `generatedAt`.
    @discardableResult
    static func saveSnapshot(_ snapshot: PhoneWidgetSnapshot) -> Bool {
        // Never let an older snapshot overwrite a newer one.
        let existing = loadSnapshot()
        if let existing,
           existing.generatedAt > snapshot.generatedAt {
            return false
        }
        var comparable = snapshot
        comparable.generatedAt = existing?.generatedAt
            ?? snapshot.generatedAt
        let contentChanged = existing == nil
            || comparable != existing
        if contentChanged {
            StoredJSON.save(
                snapshot, key: snapshotKey, defaults: defaults)
        }
        let actedBefore = loadActedEntries()
        let startedBefore = loadStartedEntries()
        let restoredBefore = loadRestoredEntries()
        pruneActedEntries(for: snapshot)
        pruneStartedEntries(for: snapshot)
        pruneRestoredEntries(for: snapshot)
        let prunedChanged = actedBefore != loadActedEntries()
            || startedBefore != loadStartedEntries()
            || restoredBefore != loadRestoredEntries()
        if contentChanged || prunedChanged {
            defaults?.synchronize()
        }
        return contentChanged || prunedChanged
    }

    /// Today's finished count and target total for the
    /// fixed-text %6 / %7 values, from the snapshot day plus
    /// widget done/undo actions the app has not applied yet.
    /// Nil when the snapshot predates the counts.
    static func todayFormatCounts(
        at date: Date = Date()
    ) -> (done: Int, target: Int)? {
        guard let snapshot = loadSnapshot(),
              let day = snapshot.day(for: date),
              var done = day.doneCount,
              let target = day.targetCount else { return nil }
        let entriesByID = Dictionary(
            day.entries.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        for action in loadPendingActions() {
            // Only actions taken after the snapshot was made can
            // be missing from its counts, and only today's
            // targets move the finished count.
            guard action.createdAt > snapshot.generatedAt else {
                continue
            }
            switch action.action {
            case "done":
                if entriesByID[action.entryID]?.isTodayTarget == true {
                    done += 1
                }
            case "undoDone":
                // The entry was done when the snapshot was made,
                // so it is absent from the day; its feedback row
                // still knows whether it was a target.
                if loadFeedbacks().contains(where: {
                    $0.entry.id == action.entryID
                        && $0.entry.isTodayTarget
                }) {
                    done -= 1
                }
            default:
                break
            }
        }
        return (done: min(max(done, 0), max(target, 0)),
                target: max(target, 0))
    }

    /// Whether an entry is a site, by the snapshot's own kind
    /// when the entry is in it, falling back to the id prefix
    /// when it is not. Sites cannot be paused or postponed
    /// from the widget / Live Activities, so their intents
    /// check this defensively even though no pause or
    /// tomorrow button is shown for a site.
    static func isSiteEntry(entryID: String) -> Bool {
        if let entry = loadSnapshot()?.days
            .flatMap(\.entries)
            .first(where: { $0.id == entryID }) {
            return entry.kind == "site"
        }
        return entryID.hasPrefix("site-")
    }

    // Pending actions (widget -> app)

    static func loadPendingActions() -> [PhoneWidgetAction] {
        StoredJSON.load(
            [PhoneWidgetAction].self, key: pendingActionsKey,
            defaults: defaults) ?? []
    }

    /// The latest pending action per entry, read once. Every
    /// surface that derives a started/paused state from the
    /// queue uses this one judgement, so the order of queued
    /// actions means the same thing everywhere: 「一時停止→開始」
    /// is a resume (started), 「開始→一時停止」 is paused. A
    /// site pause is invalid (sites cannot be paused), and a
    /// site tomorrow / undoTomorrow is invalid too (sites
    /// cannot be postponed; the button becomes また今度
    /// instead), so those are ignored and an older valid
    /// action for the same site still stands.
    static func latestPendingActionByEntryID()
        -> [String: PhoneWidgetAction] {
        var latest: [String: PhoneWidgetAction] = [:]
        for action in loadPendingActions() {
            if ["pause", "tomorrow", "undoTomorrow"]
                .contains(action.action),
               action.entryID.hasPrefix("site-") {
                continue
            }
            latest[action.entryID] = action
        }
        return latest
    }

    static func enqueueAction(_ action: PhoneWidgetAction) {
        // Sites cannot be postponed: a tomorrow (or its undo)
        // aimed at a site is dropped here, so it neither
        // queues for the app nor hides the site's row. The
        // button itself becomes また今度 for sites;
        // this guards a stale widget still offering tomorrow.
        if ["tomorrow", "undoTomorrow"].contains(action.action),
           action.entryID.hasPrefix("site-") {
            return
        }
        var pending = loadPendingActions()
        guard !pending.contains(where: { $0.id == action.id }) else { return }
        pending.append(action)
        StoredJSON.save(
            pending, key: pendingActionsKey, defaults: defaults,
            synchronize: true)
        // Optimistic display only: derive the day from the
        // operation time and the snapshot's boundary. The app
        // re-derives it when processing; points never use this.
        let displayDay = HealthStepsDisplaySnapshot.logicalDay(
            for: action.createdAt,
            dayBoundaryMinutes: loadSnapshot()?.dayBoundaryMinutes ?? 0)
        if action.action == "start" {
            markStarted(entryID: action.entryID, logicalDay: displayDay, at: action.createdAt)
        } else if action.action.hasPrefix("undo") {
            // undoDone / undoSkip / undoTomorrow: the row
            // comes back.
            unmarkActed(entryID: action.entryID, logicalDay: displayDay)
        } else {
            // done / skip / pause / tomorrow: the row leaves
            // today's list (tomorrow moves it to tomorrow).
            markActed(entryID: action.entryID, logicalDay: displayDay, at: action.createdAt)
        }
    }

    /// Removes and returns pending actions. Action IDs the app has
    /// already processed are dropped, so a repeated drain is harmless.
    static func drainPendingActions() -> [PhoneWidgetAction] {
        let pending = loadPendingActions()
        guard !pending.isEmpty else { return [] }
        defaults?.removeObject(forKey: pendingActionsKey)
        var processed = defaults?.stringArray(forKey: processedActionIDsKey) ?? []
        var fresh: [PhoneWidgetAction] = []
        for action in pending where !processed.contains(action.id.uuidString) {
            processed.append(action.id.uuidString)
            fresh.append(action)
        }
        if processed.count > 200 {
            processed.removeFirst(processed.count - 200)
        }
        defaults?.set(processed, forKey: processedActionIDsKey)
        return fresh
    }

    // Optimistically hidden entries

    private static func actedKey(entryID: String, logicalDay: Date) -> String {
        "\(Int(logicalDay.timeIntervalSince1970))|\(entryID)"
    }

    static func loadActedEntries() -> [String: Date] {
        StoredJSON.load(
            [String: Date].self, key: actedKey,
            defaults: defaults) ?? [:]
    }

    private static func saveActedEntries(_ acted: [String: Date]) {
        StoredJSON.save(acted, key: actedKey, defaults: defaults)
    }

    static func markActed(entryID: String, logicalDay: Date, at date: Date = Date()) {
        var acted = loadActedEntries()
        acted[actedKey(entryID: entryID, logicalDay: logicalDay)] = date
        saveActedEntries(acted)
    }

    static func unmarkActed(entryID: String, logicalDay: Date) {
        var acted = loadActedEntries()
        acted.removeValue(forKey: actedKey(entryID: entryID, logicalDay: logicalDay))
        saveActedEntries(acted)
    }

    static func isActed(entryID: String, logicalDay: Date) -> Bool {
        let acted = loadActedEntries()
        if acted[actedKey(entryID: entryID, logicalDay: logicalDay)] != nil { return true }
        // A task occurrence acted on a previous day stays done on
        // later days (unlike sites, which reset daily), so hide it
        // from future-day entries until a fresh snapshot arrives.
        if entryID.hasPrefix("task-") {
            return acted.keys.contains { $0.hasSuffix("|\(entryID)") }
        }
        return false
    }

    // Optimistically started entries (kept visible, unlike done/skip)

    static func loadStartedEntries() -> [String: Date] {
        StoredJSON.load(
            [String: Date].self, key: startedKey,
            defaults: defaults) ?? [:]
    }

    private static func saveStartedEntries(_ started: [String: Date]) {
        StoredJSON.save(started, key: startedKey, defaults: defaults)
    }

    static func markStarted(entryID: String, logicalDay: Date, at date: Date = Date()) {
        var started = loadStartedEntries()
        let key = actedKey(entryID: entryID, logicalDay: logicalDay)
        if let existing = started[key], existing <= date { return }
        started[key] = date
        saveStartedEntries(started)
    }

    static func startedAt(entryID: String, logicalDay: Date) -> Date? {
        loadStartedEntries()[actedKey(entryID: entryID, logicalDay: logicalDay)]
    }

    /// Entry ids with a queued action of one of `actions` that
    /// the app has not applied yet. While such an action is
    /// pending, the optimistic mark behind it must stay: pruning
    /// it on age alone would revive the row in its pre-action
    /// state before the app has confirmed anything.
    private static func pendingEntryIDs(
        actions: Set<String>
    ) -> Set<String> {
        Set(loadPendingActions()
            .filter { actions.contains($0.action) }
            .map(\.entryID))
    }

    private static func pruneStartedEntries(for snapshot: PhoneWidgetSnapshot) {
        var started = loadStartedEntries()
        guard !started.isEmpty else { return }
        let pendingStarts = pendingEntryIDs(actions: ["start"])
        var present: [String: PhoneWidgetEntry] = [:]
        for day in snapshot.days {
            for entry in day.entries {
                present[actedKey(entryID: entry.id, logicalDay: day.logicalDay)] = entry
            }
        }
        started = started.filter { key, startedAt in
            let entryID = key.split(separator: "|", maxSplits: 1)
                .last.map(String.init) ?? key
            // The app has not applied the start yet, or this
            // snapshot predates it: the mark is still unconfirmed.
            if pendingStarts.contains(entryID)
                || snapshot.generatedAt <= startedAt {
                return true
            }
            guard let entry = present[key] else { return false }
            if entry.startedAt != nil { return true }
            // A fresh snapshot that still shows the entry as not started
            // means the app state wins (for example it was completed and
            // reopened in the app).
            return snapshot.generatedAt.timeIntervalSince(startedAt) <= 120
        }
        saveStartedEntries(started)
    }

    private static func pruneActedEntries(for snapshot: PhoneWidgetSnapshot) {
        var acted = loadActedEntries()
        guard !acted.isEmpty else { return }
        // Unconfirmed actions: still queued for the app, or
        // still inside their feedback (message + undo) window.
        // Their rows stay hidden however old the mark is; only
        // once neither remains and a snapshot generated after
        // the action no longer contains the entry is the action
        // confirmed and the mark pruned.
        let pending = pendingEntryIDs(
            actions: ["done", "skip", "pause", "tomorrow"])
        let feedbackEntryIDs = Set(loadFeedbacks()
            .filter { $0.expiresAt > snapshot.generatedAt }
            .map(\.entry.id))
        let present = Set(snapshot.days.flatMap { day in
            day.entries.map { actedKey(entryID: $0.id, logicalDay: day.logicalDay) }
        })
        acted = acted.filter { key, actedAt in
            let entryID = key.split(separator: "|", maxSplits: 1)
                .last.map(String.init) ?? key
            if pending.contains(entryID)
                || feedbackEntryIDs.contains(entryID)
                || snapshot.generatedAt <= actedAt {
                return true
            }
            guard present.contains(key) else { return false }
            // A snapshot generated well after the action that still
            // contains the entry means the app state wins (for example
            // the entry was reopened in the app).
            return snapshot.generatedAt.timeIntervalSince(actedAt) <= 120
        }
        saveActedEntries(acted)
    }

    // Done/skip/tomorrow feedback rows (message + undo)

    static func loadFeedbacks() -> [PhoneWidgetFeedback] {
        StoredJSON.load(
            [PhoneWidgetFeedback].self, key: feedbackKey,
            defaults: defaults) ?? []
    }

    private static func saveFeedbacks(_ feedbacks: [PhoneWidgetFeedback]) {
        if feedbacks.isEmpty {
            defaults?.removeObject(forKey: feedbackKey)
        } else {
            StoredJSON.save(
                feedbacks, key: feedbackKey, defaults: defaults)
        }
        defaults?.synchronize()
    }

    /// Queues one row action and, for done/skip/tomorrow,
    /// leaves the same feedback row (message + undo for
    /// about ten seconds) the home-screen widget shows.
    /// Widget and Live Activity buttons share this entrance,
    /// so feedback, undo and the queued operation cannot
    /// drift apart. Returns the queued action's id.
    @discardableResult
    static func enqueueActionWithFeedback(
        entryID: String, action: String, at now: Date = Date(),
        logicalDay: Date? = nil
    ) -> UUID {
        let actionID = UUID()
        enqueueAction(PhoneWidgetAction(
            id: actionID, entryID: entryID, action: action,
            createdAt: now))
        saveActionFeedback(
            id: actionID, entryID: entryID, action: action,
            at: now, logicalDay: logicalDay)
        return actionID
    }

    /// Leaves the widget feedback row for an action that was
    /// applied directly (Live Activity buttons in the app
    /// process), without queueing it again. Undo from that
    /// row queues undoDone/undoSkip/undoTomorrow as usual.
    static func saveActionFeedback(
        id: UUID = UUID(), entryID: String, action: String,
        at now: Date = Date(), logicalDay: Date? = nil
    ) {
        guard action == "done" || action == "skip"
                || action == "tomorrow",
              let snapshot = loadSnapshot() else {
            return
        }
        let day = logicalDay.flatMap { wanted in
            snapshot.days.first { $0.logicalDay == wanted }
        } ?? snapshot.day(for: now)
        guard let day,
              var entry = day.entries.first(
                where: { $0.id == entryID }) else {
            return
        }
        if entry.startedAt == nil {
            entry.startedAt = startedAt(
                entryID: entryID, logicalDay: day.logicalDay)
        }
        saveFeedback(PhoneWidgetFeedback(
            id: id, action: action,
            logicalDay: day.logicalDay, entry: entry,
            createdAt: now,
            expiresAt: now.addingTimeInterval(10)))
    }

    static func saveFeedback(_ feedback: PhoneWidgetFeedback) {
        var feedbacks = loadFeedbacks().filter { $0.expiresAt > feedback.createdAt }
        feedbacks.removeAll { $0.id == feedback.id }
        feedbacks.append(feedback)
        saveFeedbacks(feedbacks)
    }

    /// Feedbacks still inside their display window at `date`.
    static func activeFeedbacks(at date: Date) -> [PhoneWidgetFeedback] {
        loadFeedbacks().filter { $0.createdAt <= date && date < $0.expiresAt }
    }

    /// Undoes the done/skip/tomorrow behind a feedback row.
    /// If the app has not applied the action yet, the queued
    /// action is dropped; if it already has, a reverse action
    /// (undoDone / undoSkip / undoTomorrow) is queued for the
    /// app to revert state, points and history. Either way
    /// the row stops being optimistically hidden.
    @discardableResult
    static func undoFeedback(id: UUID, at now: Date = Date()) -> PhoneWidgetFeedback? {
        var feedbacks = loadFeedbacks()
        guard let index = feedbacks.firstIndex(where: { $0.id == id }) else { return nil }
        let feedback = feedbacks.remove(at: index)
        saveFeedbacks(feedbacks)
        var pending = loadPendingActions()
        if pending.contains(where: { $0.id == id }) {
            pending.removeAll { $0.id == id }
            StoredJSON.save(
                pending, key: pendingActionsKey,
                defaults: defaults, synchronize: true)
            unmarkActed(entryID: feedback.entry.id, logicalDay: feedback.logicalDay)
        } else {
            enqueueAction(PhoneWidgetAction(
                id: UUID(), entryID: feedback.entry.id,
                action: PhoneWidgetRowAction(
                    rawValue: feedback.action)?.undoActionRaw
                    ?? "undoDone",
                createdAt: now,
                restoreStartedAt: feedback.entry.startedAt))
            // The latest snapshot no longer contains the entry, so
            // keep showing its row until the app applies the undo
            // and publishes a snapshot with it again.
            saveRestoredEntry(feedback.entry, logicalDay: feedback.logicalDay, at: now)
        }
        return feedback
    }

    // Rows restored by undo, shown until a fresh snapshot has them

    struct RestoredEntry: Codable, Equatable {
        var entry: PhoneWidgetEntry
        var logicalDay: Date
        var createdAt: Date
    }

    static func loadRestoredEntries() -> [RestoredEntry] {
        StoredJSON.load(
            [RestoredEntry].self, key: restoredKey,
            defaults: defaults) ?? []
    }

    private static func saveRestoredEntries(_ restored: [RestoredEntry]) {
        if restored.isEmpty {
            defaults?.removeObject(forKey: restoredKey)
        } else {
            StoredJSON.save(
                restored, key: restoredKey, defaults: defaults)
        }
        defaults?.synchronize()
    }

    static func saveRestoredEntry(_ entry: PhoneWidgetEntry, logicalDay: Date, at date: Date) {
        var restored = loadRestoredEntries()
        restored.removeAll { $0.entry.id == entry.id && $0.logicalDay == logicalDay }
        restored.append(RestoredEntry(entry: entry, logicalDay: logicalDay, createdAt: date))
        saveRestoredEntries(restored)
    }

    private static func pruneRestoredEntries(for snapshot: PhoneWidgetSnapshot) {
        var restored = loadRestoredEntries()
        guard !restored.isEmpty else { return }
        let pendingUndos = pendingEntryIDs(
            actions: ["undoDone", "undoSkip", "undoTomorrow"])
        let present = Set(snapshot.days.flatMap { day in
            day.entries.map { actedKey(entryID: $0.id, logicalDay: day.logicalDay) }
        })
        restored = restored.filter { item in
            if present.contains(actedKey(entryID: item.entry.id, logicalDay: item.logicalDay)) {
                return false
            }
            // The undo is still queued, or this snapshot predates
            // it: keep showing the restored row until the app
            // confirms, however long that takes.
            if pendingUndos.contains(item.entry.id)
                || snapshot.generatedAt <= item.createdAt {
                return true
            }
            // A snapshot generated well after the undo that still
            // lacks the entry means the app state wins (for example
            // the entry was deleted or expired in the app).
            return snapshot.generatedAt.timeIntervalSince(item.createdAt) <= 120
        }
        saveRestoredEntries(restored)
    }
}


/// Widget / Live Activity background photos in the App Group
/// container. Images are stored as small JPEG files (not in the
/// snapshot) so timelines and activities stay light. When the group
/// is unavailable nothing is written and reads return nil, matching
/// the snapshot store's visible-failure behaviour.
enum SurfacePhotoStore {
    static var isAvailable: Bool { PhoneWidgetAppGroup.isAvailable }

    static func loadSettings(_ kind: SurfacePhotoKind) -> SurfacePhotoSettings? {
        StoredJSON.load(
            SurfacePhotoSettings.self, key: kind.settingsKey,
            defaults: PhoneWidgetAppGroup.defaults)?.normalized
    }

    @discardableResult
    static func saveSettings(_ settings: SurfacePhotoSettings, for kind: SurfacePhotoKind) -> Bool {
        guard let defaults = PhoneWidgetAppGroup.defaults else {
            return false
        }
        // Already shared as-is: no rewrite, no synchronize.
        // (A missing or different value still writes, which
        // is the retry when sharing was unavailable before.)
        if loadSettings(kind) == settings.normalized {
            return true
        }
        return StoredJSON.save(
            settings.normalized, key: kind.settingsKey,
            defaults: defaults, synchronize: true)
    }

    private static func fileURL(_ kind: SurfacePhotoKind) -> URL? {
        PhoneWidgetAppGroup.containerURL?.appendingPathComponent(kind.fileName)
    }

    static func loadImageData(_ kind: SurfacePhotoKind) -> Data? {
        guard let url = fileURL(kind) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Existence only, without reading the whole photo:
    /// the publish path checks this on every snapshot.
    static func hasImageData(_ kind: SurfacePhotoKind) -> Bool {
        guard let url = fileURL(kind) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    @discardableResult
    static func saveImageData(_ data: Data?, for kind: SurfacePhotoKind) -> Bool {
        guard let url = fileURL(kind) else { return false }
        if loadImageData(kind) == data { return true }
        do {
            if let data {
                try data.write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return true
        } catch {
            return false
        }
    }
}


/// The small copy of today's daily-note photo in the App Group
/// container, for the daily-note widget. The app writes a shrunk
/// JPEG here whenever the note is published; the original photo in
/// the app container (and the photo library) is never modified.
/// When the group is unavailable nothing is written and reads
/// return nil, matching the other shared stores.
enum DailyNoteWidgetPhotoStore {
    private static let fileName = "daily-note-widget-photo.jpg"

    private static var fileURL: URL? {
        PhoneWidgetAppGroup.containerURL?.appendingPathComponent(fileName)
    }

    static func loadImageData() -> Data? {
        guard let url = fileURL else { return nil }
        return try? Data(contentsOf: url)
    }

    static func hasImageData() -> Bool {
        guard let url = fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    @discardableResult
    static func saveImageData(_ data: Data?) -> Bool {
        guard let url = fileURL else { return false }
        if loadImageData() == data { return true }
        do {
            if let data {
                try data.write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return true
        } catch {
            return false
        }
    }
}
