import SwiftUI

// MARK: - Points

/// Unlock prices are the same for every item in a kind: which
/// character or colour someone likes is a matter of taste, so no
/// item is priced above another in its kind. Free options stay
/// free (one character per family, plain themes, and the options
/// that were free before).
enum PointPrices {
    static let smallItem = 20
    static let theme = 30
    static let themeColor = 30
    static let character = 50
    static let icon = 40
    static let specialBackground = 40
}

/// Stamp counts that unlock the same kinds without points.
enum StampPrices {
    static let smallItem = 7
    static let themeColor = 10
    static let character = 14
    static let icon = 14
    static let specialBackground = 14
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
    /// Set once the pre-6.93 stamp thresholds have been recorded
    /// into unlockedIDs. Missing in old backups, which is how the
    /// migration knows to run for them.
    var unlockPriceVersion: Int?
    /// When each award was settled, for pruning settled
    /// records after the retention setting. Optional so older
    /// backups still decode; missing dates are treated as
    /// settled long ago only when the completion itself is
    /// outside the retention window (see reconcile).
    var awardedAtByKey: [String: Date]? = nil
    /// Points per award key, so revoking returns exactly
    /// what was given. Optional for older backups.
    var awardedPointsByKey: [String: Int]? = nil
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension PointsBackupState {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only. The theme fallbacks
    /// match the fresh-install state in `RewardPointsStore`:
    /// automatic mode with the current season as both the
    /// selected and the initial free theme. `unlockPriceVersion`
    /// stays nil when absent, which is how the legacy-unlock
    /// migration knows to run, so its absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case balance, unlockedIDs, awardedKeys, activatedAt
            case themeMode, selectedThemeID, initialFreeThemeID
            case specialBackgroundID, unlockPriceVersion
            case awardedAtByKey, awardedPointsByKey
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        balance = container.tolerant(
            Int.self, forKey: .balance,
            default: 0, label: "ポイント残高")
        unlockedIDs = container.tolerantArray(
            String.self, forKey: .unlockedIDs,
            label: "ポイントで解放したもの")
        awardedKeys = container.tolerantArray(
            String.self, forKey: .awardedKeys,
            label: "ポイント付与済みの記録")
        activatedAt = container.tolerant(
            Date.self, forKey: .activatedAt,
            default: Date(), label: "ポイント開始日時")
        themeMode = container.tolerant(
            String.self, forKey: .themeMode,
            default: "auto", label: "テーマの切り替え方法")
        selectedThemeID = container.tolerant(
            String.self, forKey: .selectedThemeID,
            default: SeasonalThemeCatalog.seasonID(for: Date()),
            label: "選択中のテーマ")
        initialFreeThemeID = container.tolerant(
            String.self, forKey: .initialFreeThemeID,
            default: SeasonalThemeCatalog.seasonID(for: Date()),
            label: "最初に使えるテーマ")
        specialBackgroundID = container.tolerant(
            String.self, forKey: .specialBackgroundID,
            default: "standard", label: "特別背景")
        unlockPriceVersion = container.tolerantOptional(
            Int.self, forKey: .unlockPriceVersion,
            label: "解放価格の版")
        awardedAtByKey = container.tolerantOptionalDictionary(
            Date.self, forKey: .awardedAtByKey,
            label: "ポイント付与日時")
        awardedPointsByKey = container.tolerantOptionalDictionary(
            Int.self, forKey: .awardedPointsByKey,
            label: "ポイント付与数")
    }
}

/// Theme choice only: a setting, kept in UserDefaults while the
/// points balance, unlocks and award ledger live in the SQLite
/// centre database. `initialFreeThemeID` travels with the choice
/// so the season that was free at first use stays free.
struct ThemeSettingsState: Codable, Equatable {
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
    private var awardedAtByKey: [String: Date] = [:]
    private var awardedPointsByKey: [String: Int] = [:]
    private(set) var unlockPriceVersion: Int = 0
    /// Completions before this moment never earn points, so existing
    /// done items are not paid out retroactively on first launch.
    private(set) var activatedAt: Date = Date()

    private nonisolated static var themeSettingsKey: String {
        AppSettings.key(.themeSettings)
    }
    /// Points start moment, kept as a setting so it survives
    /// until the database exists. Balance, unlocks and the
    /// award ledger stay in the database (the ledger is what
    /// prevents double payment); only this one date is held
    /// here, and once a points row exists the database value
    /// is the authority and this is its mirror.
    private nonisolated static let activatedAtKey =
        "pocketLink.pointsActivatedAt.v1"
    /// Pre-SQLite combined points value. Read only as a fallback
    /// for the theme choice until migration has split it out;
    /// never written any more.
    private nonisolated static let legacyStateKey = "pocketLink.points.v1"

    /// The start moment held outside the database: the
    /// setting above, or the pre-migration combined value
    /// while migration has not split it out yet.
    nonisolated static func storedActivatedAt() -> Date? {
        let defaults = UserDefaults.standard
        let epoch = defaults.double(forKey: activatedAtKey)
        if epoch > 0 {
            return Date(timeIntervalSince1970: epoch)
        }
        if let state = StoredJSON.load(
               PointsBackupState.self, key: legacyStateKey,
               defaults: defaults) {
            return state.activatedAt
        }
        return nil
    }

    nonisolated static func saveActivatedAt(_ date: Date) {
        UserDefaults.standard.set(
            date.timeIntervalSince1970, forKey: activatedAtKey)
    }

    /// Theme choice from settings. Before migration splits the
    /// old combined points value, its theme fields are the
    /// fallback, so reading points mid-migration (validation)
    /// already sees the user's choice. Nonisolated: the database
    /// layer calls this while holding its own lock.
    nonisolated static func loadThemeSettings() -> ThemeSettingsState {
        let defaults = UserDefaults.standard
        if let decoded = StoredJSON.load(
               ThemeSettingsState.self, key: themeSettingsKey,
               defaults: defaults) {
            return decoded
        }
        if let state = StoredJSON.load(
               PointsBackupState.self, key: legacyStateKey,
               defaults: defaults) {
            return ThemeSettingsState(
                themeMode: state.themeMode,
                selectedThemeID: state.selectedThemeID,
                initialFreeThemeID: state.initialFreeThemeID,
                specialBackgroundID: state.specialBackgroundID)
        }
        let season = SeasonalThemeCatalog.seasonID(for: Date())
        return ThemeSettingsState(
            themeMode: "auto", selectedThemeID: season,
            initialFreeThemeID: season, specialBackgroundID: "standard")
    }

    nonisolated static func saveThemeSettings(
        themeMode: String, selectedThemeID: String,
        initialFreeThemeID: String, specialBackgroundID: String
    ) {
        let state = ThemeSettingsState(
            themeMode: themeMode, selectedThemeID: selectedThemeID,
            initialFreeThemeID: initialFreeThemeID,
            specialBackgroundID: specialBackgroundID)
        StoredJSON.save(
            state, key: themeSettingsKey, defaults: .standard)
    }

    init() {
        if let state = CoreDatabase.loadPoints() {
            apply(state)
            // Keep the setting mirror in step with the
            // database authority (migration, a restore that
            // wrote the row through another instance).
            Self.saveActivatedAt(activatedAt)
        } else {
            // No points row yet. The theme choice may still exist
            // as a setting (or in the pre-migration value), so it
            // is kept; only a genuinely fresh install starts from
            // the current season.
            let theme = Self.loadThemeSettings()
            themeMode = theme.themeMode == "manual" ? "manual" : "auto"
            selectedThemeID = SeasonalThemeCatalog.definition(
                id: theme.selectedThemeID).id
            initialFreeThemeID = SeasonalThemeCatalog.definition(
                id: theme.initialFreeThemeID).id
            specialBackgroundID = theme.specialBackgroundID
            // The start moment is fixed the first time any
            // entrance (screen or background) creates this
            // store, and held as a setting until the database
            // can take it. Without this, a fresh install whose
            // database is only created later would move the
            // start to that later moment on every launch, and
            // completions in between would never earn.
            activatedAt = Self.storedActivatedAt() ?? Date()
            Self.saveActivatedAt(activatedAt)
            // A fresh install has nothing stamp-unlocked under the
            // old thresholds, so there is nothing to migrate.
            unlockPriceVersion = 1
            // Do not create a points row while the startup check
            // protects points, and never create the database from
            // here before the first-launch flow has made it.
            if !StartupGuard.isProtected("points"),
               CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists {
                save()
            }
        }
    }

    private func apply(_ state: PointsBackupState) {
        balance = state.balance
        unlockedIDs = Set(state.unlockedIDs)
        awardedKeys = Set(state.awardedKeys)
        awardedAtByKey = state.awardedAtByKey ?? [:]
        awardedPointsByKey = state.awardedPointsByKey ?? [:]
        activatedAt = state.activatedAt
        themeMode = state.themeMode == "manual" ? "manual" : "auto"
        selectedThemeID = SeasonalThemeCatalog.definition(id: state.selectedThemeID).id
        initialFreeThemeID = SeasonalThemeCatalog.definition(id: state.initialFreeThemeID).id
        specialBackgroundID = state.specialBackgroundID
        unlockPriceVersion = state.unlockPriceVersion ?? 0
    }

    func exportState() -> PointsBackupState {
        refreshCentreState()
        return currentState()
    }

    private func currentState() -> PointsBackupState {
        PointsBackupState(
            balance: balance,
            unlockedIDs: unlockedIDs.sorted(),
            awardedKeys: awardedKeys.sorted(),
            activatedAt: activatedAt,
            themeMode: themeMode,
            selectedThemeID: selectedThemeID,
            initialFreeThemeID: initialFreeThemeID,
            specialBackgroundID: specialBackgroundID,
            unlockPriceVersion: unlockPriceVersion,
            awardedAtByKey: awardedAtByKey,
            awardedPointsByKey: awardedPointsByKey
        )
    }

    func importState(_ state: PointsBackupState) {
        apply(state)
        persist()
    }

    /// Settings reset: theme choice returns to automatic and the
    /// special background to standard. Points, unlocks, awarded
    /// keys and the initial free theme are records, so they stay.
    func resetThemeSettings() {
        themeMode = "auto"
        selectedThemeID = initialFreeThemeID
        specialBackgroundID = "standard"
        save()
    }

    /// Re-reads the centre fields from the database and merges
    /// them in. Several store instances can exist (the screen,
    /// a background action, a Live Activity button); without
    /// this, a stale instance could pay an award key another
    /// instance already paid, or write its old balance back over
    /// a newer one. Unlocks and award keys only ever grow here;
    /// the balance and the start moment follow the database,
    /// so a stale instance cannot move the start either. (An
    /// intentional change goes through `importState`, which
    /// persists directly without refreshing first.)
    private func refreshCentreState() {
        guard let stored = CoreDatabase.loadPoints() else { return }
        balance = stored.balance
        activatedAt = stored.activatedAt
        unlockedIDs.formUnion(stored.unlockedIDs)
        awardedKeys.formUnion(stored.awardedKeys)
        for (key, date) in stored.awardedAtByKey ?? [:]
        where awardedAtByKey[key] == nil {
            awardedAtByKey[key] = date
        }
        for (key, points) in stored.awardedPointsByKey ?? [:]
        where awardedPointsByKey[key] == nil {
            awardedPointsByKey[key] = points
        }
        unlockPriceVersion = max(
            unlockPriceVersion, stored.unlockPriceVersion ?? 0)
    }

    /// Balance / unlocks / award ledger go to the database (the
    /// award ledger is what makes double payment impossible);
    /// the theme choice is a setting and stays in UserDefaults.
    /// Centre fields are refreshed first so a theme-only change
    /// never writes a stale balance back.
    private func save() {
        refreshCentreState()
        persist()
    }

    private func persist() {
        Self.saveThemeSettings(
            themeMode: themeMode,
            selectedThemeID: selectedThemeID,
            initialFreeThemeID: initialFreeThemeID,
            specialBackgroundID: specialBackgroundID)
        // The start moment is held as a setting even when
        // there is no database to write the row to yet, so
        // it cannot drift before the row exists. This also
        // keeps the mirror in step after a restore import.
        Self.saveActivatedAt(activatedAt)
        guard CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        CoreDatabase.savePoints(currentState())
    }

    // MARK: Earning

    /// Awards points once per key. The key encodes the logical day and
    /// the item, so undoing and redoing never pays twice.
    @discardableResult
    func award(key: String, points: Int) -> Bool {
        refreshCentreState()
        guard points > 0, !awardedKeys.contains(key) else { return false }
        awardedKeys.insert(key)
        awardedAtByKey[key] = Date()
        awardedPointsByKey[key] = points
        balance += points
        persist()
        return true
    }

    /// Batch form of `award` for reconciliation over many
    /// completions: the centre state is re-read once (not
    /// once per candidate), already-awarded keys are
    /// skipped, and the balance / ledger are persisted once
    /// when something was actually awarded. Keys, amounts
    /// and once-only meaning are the same as `award`.
    func awardAll(_ awards: [(key: String, points: Int)]) {
        guard !awards.isEmpty else { return }
        refreshCentreState()
        var changed = false
        for award in awards
        where award.points > 0
            && !awardedKeys.contains(award.key) {
            awardedKeys.insert(award.key)
            awardedAtByKey[award.key] = Date()
            awardedPointsByKey[award.key] = award.points
            balance += award.points
            changed = true
        }
        if changed { persist() }
    }

    func hasAwarded(key: String) -> Bool { awardedKeys.contains(key) }

    /// Batch form of `revoke`, mirroring `awardAll`: the
    /// centre state is re-read once (not once per candidate),
    /// keys that were never awarded are skipped, and the
    /// balance / ledger are persisted once when something
    /// was actually revoked. Keys, amounts and the
    /// below-zero meaning are the same as `revoke`.
    func revokeAll(_ revocations: [(key: String, points: Int)]) {
        guard !revocations.isEmpty else { return }
        refreshCentreState()
        var changed = false
        for revocation in revocations
        where awardedKeys.contains(revocation.key) {
            awardedKeys.remove(revocation.key)
            let given = awardedPointsByKey
                .removeValue(forKey: revocation.key)
                ?? revocation.points
            awardedAtByKey.removeValue(forKey: revocation.key)
            balance -= given
            changed = true
        }
        if changed { persist() }
    }

    /// Takes back an award (widget undo of an applied done), so the
    /// balance and the once-only key both return to before. Redoing
    /// the completion afterwards awards again, netting the same.
    @discardableResult
    func revoke(key: String, points: Int) -> Bool {
        refreshCentreState()
        guard awardedKeys.contains(key) else { return false }
        awardedKeys.remove(key)
        let given = awardedPointsByKey.removeValue(forKey: key)
            ?? points
        awardedAtByKey.removeValue(forKey: key)
        // May go below zero when the points were already
        // spent: stopping at zero would pay again on redo.
        balance -= given
        persist()
        return true
    }

    /// Settled award records older than the retention
    /// setting, ready to drop. Unsettled widget / Watch
    /// actions are not in this ledger yet, so they can never
    /// be pruned before they are applied and settled.
    var prunableAwardKeys: [String] {
        let days = AppSettings.int(.pointsRecordRetentionDays)
        guard days > 0 else { return [] }
        let cutoff = Calendar.current.date(
            byAdding: .day, value: -days,
            to: DayBoundary.logicalDate(for: Date()))
            ?? Date()
        return awardedKeys.filter { key in
            guard let date = awardedAtByKey[key] else {
                // No settled date (older backup): judge by a
                // date encoded in the key when there is one;
                // otherwise keep it, so a still-recent
                // completion is never paid twice.
                return Self.keyDay(key).map { $0 < cutoff }
                    ?? false
            }
            return DayBoundary.logicalDate(for: date) < cutoff
        }.sorted()
    }

    private static func keyDay(_ key: String) -> Date? {
        let head = String(key.prefix(10))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: head)
    }

    /// Drops settled records past the retention setting.
    /// Balance and unlocks never change here.
    @discardableResult
    func pruneSettledAwards() -> Int {
        refreshCentreState()
        let keys = prunableAwardKeys
        guard !keys.isEmpty else { return 0 }
        for key in keys {
            awardedKeys.remove(key)
            awardedAtByKey.removeValue(forKey: key)
            awardedPointsByKey.removeValue(forKey: key)
        }
        persist()
        return keys.count
    }

    var settledAwardCount: Int { awardedKeys.count }

    // MARK: Unlocking

    func isPointUnlocked(_ id: String) -> Bool { unlockedIDs.contains(id) }

    /// Records items that were already open under the old stamp
    /// thresholds so the unified prices never re-lock them.
    func recordLegacyStampUnlocks(_ ids: [String]) {
        refreshCentreState()
        unlockedIDs.formUnion(ids)
        unlockPriceVersion = 1
        persist()
    }

    @discardableResult
    func buy(id: String, price: Int) -> Bool {
        refreshCentreState()
        guard !unlockedIDs.contains(id), balance >= price else { return false }
        balance -= price
        unlockedIDs.insert(id)
        persist()
        return true
    }

    // MARK: Themes

    func isThemeAvailable(_ id: String, on date: Date = Date()) -> Bool {
        // Plain themes are always selectable without points.
        if SeasonalThemeCatalog.definition(id: id).isPlain { return true }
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

    func isSpecialBackgroundAvailable(_ id: String, stampProgress: Int = 0) -> Bool {
        id == "standard" || specialBackgroundID == id
            || unlockedIDs.contains("background:\(id)")
            || stampProgress >= StampPrices.specialBackground
    }

    func selectSpecialBackground(_ id: String) {
        specialBackgroundID = id
        save()
    }
}

// MARK: - Colours and decorations

extension SeasonalThemeDefinition {
    /// Text colour on the theme background. "テーマなし" follows
    /// the system appearance (its background is the system
    /// background), so dark mode needs light text; solid colours
    /// and seasonal themes keep their fixed colour.
    var onBackgroundColor: Color {
        id == SeasonalThemeCatalog.none.id ? .primary : Color(hex: onBackgroundHex)
    }

    func palette(darkAppearance: Bool) -> ThemePalette {
        let hex = cardPaletteHex(darkAppearance: darkAppearance)
        return ThemePalette(card: Color(hex: hex.background),
                            text: Color(hex: hex.text),
                            secondary: Color(hex: hex.secondary),
                            isDark: hex.isDark)
    }
}

/// Card colours for the current theme. Injected once at the root
/// so list rows, cards and the tag bar all follow the theme
/// instead of each screen picking its own fixed colours.
struct ThemePalette: Equatable {
    var card: Color
    var text: Color
    var secondary: Color
    var isDark: Bool

    static let standard = ThemePalette(card: .white,
                                       text: Color(hex: "1C1C1E"),
                                       secondary: Color(hex: "48484A"),
                                       isDark: false)
}

private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette.standard
}

extension EnvironmentValues {
    var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: String) {
        self.init(hex: hex, brightness: 1)
    }

    /// Hex colour scaled toward black. Used to turn the pale seasonal
    /// pastels into an opaque dark background in dark mode, instead of
    /// drawing them translucent over a light backdrop (which looked
    /// like a whitish haze).
    init(hex: String, brightness: Double) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255 * brightness,
            green: Double((value >> 8) & 0xFF) / 255 * brightness,
            blue: Double(value & 0xFF) / 255 * brightness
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
    /// Widget previews draw dark ink text on the pastel, so they keep
    /// the pastel in dark mode instead of the darkened background.
    var keepsPastelInDarkMode: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var count: Int {
        // Plain themes never show decorations, even with a special
        // background selected.
        if theme.isPlain { return 0 }
        return specialBackgroundID == "standard" ? 24 : 38
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if showsGradient {
                    if theme.id == SeasonalThemeCatalog.none.id {
                        Color(.systemBackground)
                    } else {
                        LinearGradient(
                            colors: theme.backgroundHex.map {
                                Color(hex: $0, brightness: dark && !keepsPastelInDarkMode && !theme.isPlain ? 0.30 : 1)
                            },
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    }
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
        let colors = theme.decorationHexes
        return Image(systemName: symbols[index % symbols.count])
            .font(.system(size: 10 + CGFloat(index % 4) * 3, weight: .bold))
            .foregroundStyle(Color(hex: colors[index % colors.count]).opacity(0.50))
            .shadow(color: (dark ? Color.black : Color.white).opacity(0.55),
                    radius: 2, x: 0, y: 1)
            .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
            // Keep decorations out of the header / tag-bar area at
            // the top; cards and chips are opaque enough that the
            // rest sits behind the content.
            .position(x: size.width * (0.04 + 0.92 * seed),
                      y: size.height * (0.20 + 0.78 * seedY))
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

    /// Value only: the category is already the pull-down title, so
    /// strip prefixes like "マフラー色：" or wrappers like "キャラクター「…」".
    private var displayTitle: String {
        var title = item.title
        if let range = title.range(of: "：") {
            title = String(title[range.upperBound...])
        }
        if title.hasSuffix("」"), let open = title.firstIndex(of: "「") {
            title = String(title[title.index(after: open)..<title.index(before: title.endIndex)])
        }
        return title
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
                    Text(displayTitle).foregroundStyle(unlocked ? Color.primary : Color.secondary)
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
    var stampProgress: Int = 0
    var onChange: () -> Void = {}

    var seasonalDisclosure: some View {
        DisclosureGroup("テーマ") {
            Picker("テーマ", selection: Binding(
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
            .labelsHidden()
            .tint(.primary)
            ForEach(SeasonalThemeCatalog.all) { theme in
                themeRow(theme)
            }
        }
    }

    var specialBackgroundDisclosure: some View {
        DisclosureGroup("特別背景") {
            ForEach(RewardPointsStore.specialBackgrounds, id: \.id) { background in
                specialBackgroundRow(background)
            }
        }
    }

    var body: some View {
        Section {
            seasonalDisclosure
            specialBackgroundDisclosure
        }
    }

    /// The swatch beside a theme name. Plain colour themes are
    /// named after their background colour, so the square shows
    /// that colour (with an outline so white stays visible);
    /// their accent colour is chosen for text on that background
    /// and reads as the opposite colour. Seasonal and event
    /// themes keep their symbol in the theme accent colour.
    @ViewBuilder
    private func themeSwatch(_ theme: SeasonalThemeDefinition) -> some View {
        if theme.isPlain, theme.id != SeasonalThemeCatalog.none.id {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hex: theme.backgroundHex.first ?? theme.accentHex))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                )
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: theme.symbol)
                .foregroundStyle(Color(hex: theme.accentHex))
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
                themeSwatch(theme)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).foregroundStyle(available ? Color.primary : Color.secondary)
                    if theme.isPlain || theme.isEvent || theme.id == points.initialFreeThemeID {
                        Text(theme.isEvent
                             ? (inPeriod ? "イベント期間中" : "イベントテーマ")
                             : "最初から選べます")
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
        let available = points.isSpecialBackgroundAvailable(background.id, stampProgress: stampProgress)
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(background.title).foregroundStyle(available ? Color.primary : Color.secondary)
                    if !available {
                        Text("スタンプ\(StampPrices.specialBackground)個でも解放")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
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
