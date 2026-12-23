import SwiftUI

// MARK: - Points

enum PointPrices {
    static let smallItem = 5
    static let theme = 10
    static let character = 10
    static let icon = 15
    static let specialBackground = 20
}

struct PointsBackupState: Codable, Equatable {
    var balance: Int
    var unlockedIDs: [String]
    var awardedKeys: [String]
    var activatedAt: Date
    var themeMode: String
    var selectedThemeID: String
    var initialFreeThemeID: String
    var specialBackgroundID: String
}

/// Spendable points, kept separate from stamps. Stamps keep working
/// exactly as before; points are an additional way to unlock things
/// in the order the user wants. The balance starts at 0 and is never
/// converted from stamps.
@MainActor
final class RewardPointsStore: ObservableObject {
    @Published private(set) var balance: Int = 0
    @Published private(set) var unlockedIDs: Set<String> = []
    /// "auto" (season/event follows the date) or "manual".
    @Published private(set) var themeMode: String = "auto"
    @Published private(set) var selectedThemeID: String = SeasonalThemeCatalog.spring.id
    @Published private(set) var initialFreeThemeID: String = SeasonalThemeCatalog.spring.id
    /// "standard", "starry" or "petalSnow".
    @Published private(set) var specialBackgroundID: String = "standard"

    private var awardedKeys: Set<String> = []
    /// Completions before this moment never earn points, so existing
    /// done items are not paid out retroactively on first launch.
    private(set) var activatedAt: Date = Date()

    private let stateKey = "pocketLink.points.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: stateKey),
           let state = try? JSONDecoder().decode(PointsBackupState.self, from: data) {
            apply(state)
        } else {
            // One season is selectable from the start: the current one.
            initialFreeThemeID = SeasonalThemeCatalog.seasonID(for: Date())
            selectedThemeID = initialFreeThemeID
            activatedAt = Date()
            save()
        }
    }

    private func apply(_ state: PointsBackupState) {
        balance = max(0, state.balance)
        unlockedIDs = Set(state.unlockedIDs)
        awardedKeys = Set(state.awardedKeys)
        activatedAt = state.activatedAt
        themeMode = state.themeMode == "manual" ? "manual" : "auto"
        selectedThemeID = SeasonalThemeCatalog.definition(id: state.selectedThemeID).id
        initialFreeThemeID = SeasonalThemeCatalog.definition(id: state.initialFreeThemeID).id
        specialBackgroundID = state.specialBackgroundID
    }

    func exportState() -> PointsBackupState {
        PointsBackupState(
            balance: balance,
            unlockedIDs: unlockedIDs.sorted(),
            awardedKeys: awardedKeys.sorted(),
            activatedAt: activatedAt,
            themeMode: themeMode,
            selectedThemeID: selectedThemeID,
            initialFreeThemeID: initialFreeThemeID,
            specialBackgroundID: specialBackgroundID
        )
    }

    func importState(_ state: PointsBackupState) {
        apply(state)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(exportState()) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
    }

    // MARK: Earning

    /// Awards points once per key. The key encodes the logical day and
    /// the item, so undoing and redoing never pays twice.
    @discardableResult
    func award(key: String, points: Int) -> Bool {
        guard points > 0, !awardedKeys.contains(key) else { return false }
        awardedKeys.insert(key)
        balance += points
        save()
        return true
    }

    func hasAwarded(key: String) -> Bool { awardedKeys.contains(key) }

    // MARK: Unlocking

    func isPointUnlocked(_ id: String) -> Bool { unlockedIDs.contains(id) }

    @discardableResult
    func buy(id: String, price: Int) -> Bool {
        guard !unlockedIDs.contains(id), balance >= price else { return false }
        balance -= price
        unlockedIDs.insert(id)
        save()
        return true
    }

    // MARK: Themes

    func isThemeAvailable(_ id: String, on date: Date = Date()) -> Bool {
        if id == initialFreeThemeID { return true }
        if unlockedIDs.contains("theme:\(id)") { return true }
        // A theme selected during its event period stays selected
        // after the period ends, until the user changes it.
        if themeMode == "manual", selectedThemeID == id { return true }
        return SeasonalThemeCatalog.definition(id: id).isInEventPeriod(on: date)
    }

    func resolvedThemeID(on date: Date = Date()) -> String {
        if themeMode == "manual" { return selectedThemeID }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: date) {
            return event.id
        }
        let season = SeasonalThemeCatalog.seasonID(for: date)
        return isThemeAvailable(season, on: date) ? season : initialFreeThemeID
    }

    var resolvedTheme: SeasonalThemeDefinition {
        SeasonalThemeCatalog.definition(id: resolvedThemeID())
    }

    func setThemeAuto() {
        themeMode = "auto"
        save()
    }

    func selectTheme(_ id: String) {
        themeMode = "manual"
        selectedThemeID = SeasonalThemeCatalog.definition(id: id).id
        save()
    }

    // MARK: Special backgrounds

    struct SpecialBackgroundOption: Identifiable {
        var id: String
        var title: String
        var symbol: String
    }

    static let specialBackgrounds: [SpecialBackgroundOption] = [
        .init(id: "standard", title: "いつもの背景", symbol: "photo"),
        .init(id: "starry", title: "ほしぞら背景", symbol: "sparkles"),
        .init(id: "petalSnow", title: "花びらと雪の背景", symbol: "camera.macro")
    ]

    func isSpecialBackgroundAvailable(_ id: String) -> Bool {
        id == "standard" || specialBackgroundID == id || unlockedIDs.contains("background:\(id)")
    }

    func selectSpecialBackground(_ id: String) {
        specialBackgroundID = id
        save()
    }
}

// MARK: - Colours and decorations

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Seasonal gradient plus scattered decorations. Drawn over the room
/// background, and over a custom photo background when one is set, so
/// the photo stays visible with seasonal decorations on top.
struct SeasonalDecorationView: View {
    let theme: SeasonalThemeDefinition
    var specialBackgroundID: String = "standard"
    var showsGradient: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var count: Int { specialBackgroundID == "standard" ? 14 : 30 }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if showsGradient {
                    LinearGradient(
                        colors: theme.backgroundHex.map { Color(hex: $0).opacity(dark ? 0.35 : 0.72) },
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                }
                ForEach(0..<count, id: \.self) { index in
                    decoration(index: index, size: geo.size)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func decoration(index: Int, size: CGSize) -> some View {
        // Deterministic pseudo-random placement, stable between redraws.
        let seed = Double((index * 73 + 19) % 97) / 97
        let seedY = Double((index * 41 + 7) % 89) / 89
        let symbols = specialBackgroundID == "starry"
            ? ["star.fill", "sparkles", "moon.fill"]
            : (specialBackgroundID == "petalSnow"
                ? ["camera.macro", "snowflake", "heart.fill", "sparkles"]
                : theme.decorationSymbols)
        return Image(systemName: symbols[index % symbols.count])
            .font(.system(size: 13 + CGFloat(index % 4) * 5, weight: .semibold))
            .foregroundStyle(Color(hex: theme.accentHex).opacity(dark ? 0.5 : 0.42))
            .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
            .position(x: size.width * (0.04 + 0.92 * seed),
                      y: size.height * (0.03 + 0.94 * seedY))
    }
}

// MARK: - Settings UI

struct PointCatalogItem: Identifiable {
    var id: String
    var title: String
    var symbol: String
    var price: Int
    var requiredStamps: Int
}

/// One row of the points shop. Tapping a locked row buys it when the
/// balance covers the price; stamp-unlocked rows simply select.
struct PointShopRow: View {
    let item: PointCatalogItem
    let stampProgress: Int
    let balance: Int
    let isPointUnlocked: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onBuy: () -> Void

    private var unlocked: Bool {
        stampProgress >= item.requiredStamps || isPointUnlocked || isSelected
    }

    var body: some View {
        Button {
            if unlocked { onSelect() } else { onBuy() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .foregroundStyle(unlocked ? Color.pink : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).foregroundStyle(unlocked ? Color.primary : Color.secondary)
                    if !unlocked {
                        Text("\(item.price)ポイントで解放（今\(balance)）・スタンプ\(item.requiredStamps)個でも解放")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Text("選択中").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.pink)
                } else if unlocked {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                } else {
                    Label("\(item.price)", systemImage: "star.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(balance >= item.price ? Color.orange : Color.secondary)
                }
            }
        }
        .disabled(!unlocked && balance < item.price)
    }
}

struct SeasonalThemeSettingsSection: View {
    @ObservedObject var points: RewardPointsStore
    var onChange: () -> Void = {}

    var body: some View {
        Section {
            HStack {
                Label("ポイント", systemImage: "star.circle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Text("\(points.balance)")
                    .font(.headline)
                Text("済み1件で1、全部済みで追加2")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("季節テーマ", selection: Binding(
                get: { points.themeMode },
                set: { value in
                    if value == "auto" { points.setThemeAuto() }
                    else { points.selectTheme(points.resolvedThemeID()) }
                    onChange()
                }
            )) {
                Text("自動").tag("auto")
                Text("自分で選ぶ").tag("manual")
            }
            .tint(.primary)
            ForEach(SeasonalThemeCatalog.all) { theme in
                themeRow(theme)
            }
            ForEach(RewardPointsStore.specialBackgrounds, id: \.id) { background in
                specialBackgroundRow(background)
            }
        } header: {
            Text("季節テーマとポイント")
        } footer: {
            Text("自動では季節とイベント期間に合わせて変わります。イベントテーマは期間中は誰でも使えて、選んだままなら期間が終わってもそのままです。他の季節テーマは\(PointPrices.theme)ポイントで解放できます。")
        }
    }

    private func themeRow(_ theme: SeasonalThemeDefinition) -> some View {
        let available = points.isThemeAvailable(theme.id)
        let selected = points.themeMode == "manual" && points.selectedThemeID == theme.id
        let inPeriod = theme.isInEventPeriod(on: Date())
        return Button {
            if available {
                points.selectTheme(theme.id)
            } else if points.buy(id: "theme:\(theme.id)", price: PointPrices.theme) {
                points.selectTheme(theme.id)
            }
            onChange()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: theme.symbol)
                    .foregroundStyle(Color(hex: theme.accentHex))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).foregroundStyle(available ? Color.primary : Color.secondary)
                    Text(theme.isEvent
                         ? (inPeriod ? "イベント期間中" : "イベントテーマ")
                         : (theme.id == points.initialFreeThemeID ? "最初から選べます" : "季節テーマ"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected {
                    Text("選択中").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.pink)
                } else if available {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                } else {
                    Label("\(PointPrices.theme)", systemImage: "star.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(points.balance >= PointPrices.theme ? Color.orange : Color.secondary)
                }
            }
        }
        .disabled(!available && points.balance < PointPrices.theme)
    }

    private func specialBackgroundRow(_ background: RewardPointsStore.SpecialBackgroundOption) -> some View {
        let available = points.isSpecialBackgroundAvailable(background.id)
        let selected = points.specialBackgroundID == background.id
        return Button {
            if available {
                points.selectSpecialBackground(background.id)
            } else if points.buy(id: "background:\(background.id)", price: PointPrices.specialBackground) {
                points.selectSpecialBackground(background.id)
            }
            onChange()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: background.symbol)
                    .foregroundStyle(available ? Color.purple : Color.secondary)
                    .frame(width: 24)
                Text(background.title).foregroundStyle(available ? Color.primary : Color.secondary)
                Spacer()
                if selected {
                    Text("選択中").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.pink)
                } else if available {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                } else {
                    Label("\(PointPrices.specialBackground)", systemImage: "star.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(points.balance >= PointPrices.specialBackground ? Color.orange : Color.secondary)
                }
            }
        }
        .disabled(!available && points.balance < PointPrices.specialBackground)
    }
}
