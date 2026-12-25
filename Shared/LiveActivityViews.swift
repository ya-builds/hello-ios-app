#if os(iOS)
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Shared Live Activity drawing, used by the widget extension for
/// the real activities and by the app settings for the previews, so
/// the preview cannot drift from what the Lock Screen and Dynamic
/// Island actually show. `interactive: false` renders the same
/// buttons as static labels for the settings preview.

// MARK: - Common pieces

/// Compact Dynamic Island name, cut to the user-chosen character
/// count from the left with an ellipsis. The island width (and
/// whether iOS hides the clock/battery) depends on the device,
/// so the count is a setting rather than a fixed width.
func dynamicIslandName(_ title: String, limit: Int) -> String {
    let limit = min(max(limit, 1), 10)
    guard title.count > limit else { return title }
    return String(title.prefix(limit)) + "…"
}

/// Measured width of compact Dynamic Island text. Giving the
/// compact leading/trailing views this explicit width (instead
/// of leaving their size to the island's proposal) is what makes
/// the island actually narrow when the shown name is short;
/// with only `fixedSize` the island kept the wide layout even
/// for a one-character name.
func dynamicIslandTextWidth(_ text: String,
                            textStyle: UIFont.TextStyle,
                            weight: UIFont.Weight) -> CGFloat {
    let base = UIFont.preferredFont(forTextStyle: textStyle)
    let font = UIFont.systemFont(ofSize: base.pointSize, weight: weight)
    let width = (text as NSString)
        .size(withAttributes: [.font: font]).width
    return ceil(width) + 2
}

/// Compact Dynamic Island name at its measured width, shared by
/// the started-entry and remaining-tasks islands so both narrow
/// the same way when the name is short.
struct DynamicIslandCompactName: View {
    let text: String
    var color: Color = .white

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: dynamicIslandTextWidth(
                text, textStyle: .footnote, weight: .semibold),
                   alignment: .leading)
    }
}

/// Compact Dynamic Island leading side, shared by the
/// started-entry and remaining-tasks islands: the combinable
/// icon, character and name items, each at a fixed width, with
/// the whole row framed at the sum of those widths.
///
/// The explicit total matters. An `HStack` of an SF Symbol, the
/// drawn character (a `ZStack` of flexible shapes) and the name
/// accepted the island's full width proposal, so the island
/// stayed wide even when the name was cut to one character;
/// name-only narrowed correctly. Pinning every item and the
/// row itself makes the island follow the name length again.
struct DynamicIslandCompactLeading: View {
    /// SF Symbol for the icon item, nil when it is off.
    var iconSystemName: String? = nil
    var iconColor: Color = .white
    /// Character item, already drawn at compact size, nil when
    /// it is off.
    var character: AnyView? = nil
    /// Name item, nil when it is off.
    var name: String? = nil
    var nameColor: Color = .white

    static let iconWidth: CGFloat = 20
    static let characterWidth: CGFloat = 27
    static let itemSpacing: CGFloat = 4
    static let itemHeight: CGFloat = 27

    private var nameWidth: CGFloat {
        guard let name else { return 0 }
        return dynamicIslandTextWidth(
            name, textStyle: .footnote, weight: .semibold)
    }

    private var totalWidth: CGFloat {
        var widths: [CGFloat] = []
        if iconSystemName != nil { widths.append(Self.iconWidth) }
        if character != nil { widths.append(Self.characterWidth) }
        if name != nil { widths.append(nameWidth) }
        guard !widths.isEmpty else { return 0 }
        return widths.reduce(0, +)
            + Self.itemSpacing * CGFloat(widths.count - 1)
    }

    var body: some View {
        HStack(spacing: Self.itemSpacing) {
            if let iconSystemName {
                Image(systemName: iconSystemName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(iconColor)
                    .frame(width: Self.iconWidth,
                           height: Self.itemHeight)
            }
            if let character {
                character
                    .frame(width: Self.characterWidth,
                           height: Self.itemHeight)
                    .clipped()
            }
            if let name {
                DynamicIslandCompactName(text: name, color: nameColor)
            }
        }
        .frame(width: totalWidth, height: Self.itemHeight,
               alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
    }
}

extension RemainingLockCharacterSize {
    /// Lock Screen character size in points for a surface whose
    /// standard size is `standard`; なし is 0, which callers
    /// treat as hidden (character and fallback alike). Shared by
    /// the Pomodoro and remaining-task Lock Screen contents so
    /// 小 / 標準 / 大 mean the same proportion everywhere.
    func pointSize(standard: CGFloat) -> CGFloat {
        switch self {
        case .none: return 0
        case .small: return standard * 0.67
        case .standard: return standard
        case .large: return standard * 1.47
        }
    }
}

/// Small drawn character face for widgets and Live Activities.
struct WidgetCharacterFace: View {
    var characterID: String = "bear"
    var sleeping: Bool = false
    var size: CGFloat = 56
    var accent: Color = .pink

    var body: some View {
        CharacterFigureView(character: characterID, size: size, sleeping: sleeping)
            .frame(width: size * 1.12, height: size * 1.1)
            .accessibilityHidden(true)
    }
}

/// Seasonal decorations around the edge of a Live Activity lock
/// screen view, scattered along the perimeter where they do not
/// sit under the text or buttons.
struct LiveActivitySeasonalDecorations: View {
    let theme: SeasonalThemeDefinition

    init(backgroundHex: [String]) {
        theme = SeasonalThemeCatalog.definition(backgroundHex: backgroundHex)
    }

    init(theme: SeasonalThemeDefinition) {
        self.theme = theme
    }

    @ViewBuilder
    var body: some View {
        if theme.isPlain {
            EmptyView()
        } else {
            GeometryReader { geo in
                let spots: [(CGFloat, CGFloat)] = [
                    (0.03, 0.10), (0.10, 0.92), (0.24, 0.04), (0.42, 0.96),
                    (0.60, 0.04), (0.78, 0.94), (0.93, 0.08), (0.97, 0.55),
                    (0.03, 0.52), (0.88, 0.96), (0.16, 0.06), (0.70, 0.05),
                ]
                ForEach(0..<spots.count, id: \.self) { index in
                    Image(systemName: theme.decorationSymbols[index % theme.decorationSymbols.count])
                        .font(.system(size: 10 + CGFloat(index % 3) * 3, weight: .bold))
                        .foregroundStyle(Color(hex: theme.decorationHexes[index % theme.decorationHexes.count]).opacity(0.50))
                        .shadow(color: Color.white.opacity(0.35), radius: 1, x: 0, y: 1)
                        .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
                        .position(x: geo.size.width * spots[index].0,
                                  y: geo.size.height * spots[index].1)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Lock-screen Live Activity text colour. Seasonal themes keep the
/// white text; plain light themes need dark text, and a photo
/// background (dark veil) always keeps white.
func liveActivityForeground(backgroundHex: [String],
                            photo: SurfacePhotoSettings?) -> Color {
    if photo?.enabled == true { return .white }
    let theme = SeasonalThemeCatalog.definition(backgroundHex: backgroundHex)
    return theme.isPlain ? Color(hex: theme.onBackgroundHex) : .white
}

/// User-chosen background photo for a widget / Live Activity, read
/// from the App Group container. A veil sits over the photo so the
/// foreground text stays readable.
struct SurfacePhotoBackgroundView: View {
    let kind: SurfacePhotoKind
    let settings: SurfacePhotoSettings
    var veilOpacity: Double = 0.45
    var veilColor: Color = .white

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.white
                if settings.enabled,
                   let data = SurfacePhotoStore.loadImageData(kind),
                   let image = UIImage(data: data) {
                    photoImage(image, size: geo.size)
                }
                veilColor.opacity(veilOpacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func photoImage(_ image: UIImage, size: CGSize) -> some View {
        switch settings.mode {
        case "fit":
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
        case "adjust":
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(CGFloat(max(0.5, min(3, settings.scale))))
                .offset(x: CGFloat(settings.offsetX) * size.width * 0.35,
                        y: CGFloat(settings.offsetY) * size.height * 0.35)
                .clipped()
        default:
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }
}

extension View {
    /// Live Activity lock-screen photo background. Falls back to
    /// the activity background tint when no photo is enabled.
    func liveActivityPhotoBackground(_ settings: SurfacePhotoSettings?) -> some View {
        background {
            if let settings, settings.enabled,
               SurfacePhotoStore.loadImageData(.liveActivity) != nil {
                SurfacePhotoBackgroundView(
                    kind: .liveActivity,
                    settings: settings,
                    veilOpacity: 0.45,
                    veilColor: .black
                )
            }
        }
    }
}

/// Capsule action button shared by the Live Activities; static in
/// the settings preview, an intent button in the real activity.
/// The intent is a concrete case (not a generic parameter) so
/// AppIntents metadata extraction sees the real intent types.
enum LiveActivityButtonAction {
    case pomodoro(String)
    case started(entryID: String, action: String)
    case remaining(entryID: String, action: String)
}

struct LiveActivityCapsuleButton: View {
    let title: String
    let icon: String
    let inkHex: String
    let interactive: Bool
    var height: CGFloat = 40
    var fontSize: CGFloat? = nil
    let action: LiveActivityButtonAction

    var body: some View {
        Group {
            #if MAIN_APP
            label
            #else
            if interactive {
                switch action {
                case .pomodoro(let value):
                    Button(intent: PomodoroLiveActivityIntent(action: value)) { label }
                case .started(let entryID, let value):
                    Button(intent: StartedEntryLiveActivityIntent(
                        entryID: entryID, action: value)) { label }
                case .remaining(let entryID, let value):
                    Button(intent: RemainingTaskLiveActivityIntent(
                        entryID: entryID, action: value)) { label }
                }
            } else {
                label
            }
            #endif
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .background(Color(hex: inkHex), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
        .accessibilityLabel(title)
    }

    private var label: some View {
        Label(title, systemImage: icon)
            .font(fontSize.map { Font.system(size: $0).weight(.bold) }
                  ?? .headline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

// MARK: - Pomodoro

extension PomodoroLiveActivityAttributes.ContentState {
    /// When the phase end passes while the app is closed, iOS marks
    /// the activity stale; show the awaiting-choice phase then.
    func effectivePhase(isStale: Bool) -> PomodoroPhase {
        guard isStale else { return phase }
        switch phase {
        case .focus: return .awaitingBreak
        case .breakTime, .longBreak: return .awaitingFocus
        default: return phase
        }
    }

    func effectiveCompletedCount(isStale: Bool) -> Int {
        completedFocusCount + (isStale && phase == .focus ? 1 : 0)
    }
}

struct PomodoroLiveActivityCharacter: View {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false
    var size: CGFloat

    var body: some View {
        if state.showsCharacter {
            WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: state.effectivePhase(isStale: isStale).isBreak,
                size: size,
                accent: Color(hex: state.accentHex)
            )
        } else {
            TomatoIcon(size: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

struct PomodoroLiveActivityTimer: View {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        if state.phase.isRunningPhase, !state.isPaused,
           let endsAt = state.endsAt, endsAt > Date(), !isStale {
            Text(timerInterval: Date()...endsAt, countsDown: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if let paused = state.pausedRemainingSeconds {
            Text(PomodoroStore.formatRemaining(paused))
                .lineLimit(1)
        } else {
            Text("0:00")
                .lineLimit(1)
        }
    }
}

struct PomodoroLiveActivityButtons: View {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false
    var interactive: Bool = true

    var body: some View {
        if state.appLockDisplay == .show {
            HStack(spacing: 8) {
                switch state.effectivePhase(isStale: isStale) {
                case .focus, .breakTime, .longBreak:
                    button(action: "togglePause",
                           title: state.isPaused ? "再開" : "停止",
                           icon: state.isPaused ? "play.fill" : "pause.fill")
                    button(action: "end", title: "終わる", icon: "stop.fill")
                case .awaitingBreak:
                    button(action: "startBreak", title: "休憩する", icon: "cup.and.saucer.fill")
                    button(action: "end", title: "終わる", icon: "stop.fill")
                case .awaitingFocus:
                    button(action: "startFocus", title: "始める", icon: "play.fill")
                    button(action: "end", title: "終わる", icon: "stop.fill")
                case .idle:
                    EmptyView()
                }
            }
        }
    }

    private func button(action: String, title: String, icon: String) -> some View {
        LiveActivityCapsuleButton(
            title: title, icon: icon, inkHex: state.inkHex,
            interactive: interactive, action: .pomodoro(action))
    }
}

/// Lock Screen content of the Pomodoro Live Activity (without the
/// activity background tint, which the widget adds).
struct PomodoroLiveActivityLockContent: View {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false
    var interactive: Bool = true

    /// Standard is the 54pt shown before the size setting
    /// existed; なし is 0 and hides the character (and the
    /// tomato fallback) entirely.
    private var characterSize: CGFloat {
        state.lockCharacterSize.pointSize(standard: 54)
    }

    var body: some View {
        if state.appLockDisplay == .hide {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.title3.weight(.bold))
                Text("ロック中")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(14)
            .foregroundStyle(liveActivityForeground(backgroundHex: state.backgroundHex,
                                                    photo: state.photo))
            .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
            .liveActivityPhotoBackground(state.photo)
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    if characterSize > 0 {
                        PomodoroLiveActivityCharacter(
                            state: state, isStale: isStale,
                            size: characterSize)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        PomodoroTomatoLabel(
                            text: state.effectivePhase(isStale: isStale).label,
                            iconSize: 24)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                        if state.effectiveCompletedCount(isStale: isStale) > 0 {
                            Text("\(state.effectiveCompletedCount(isStale: isStale))回終わり")
                                .font(.subheadline.weight(.semibold))
                                .opacity(0.88)
                        }
                        if state.isPaused {
                            Text("停止中")
                                .font(.subheadline.weight(.semibold))
                                .opacity(0.88)
                        }
                    }
                    Spacer(minLength: 8)
                    PomodoroLiveActivityTimer(state: state, isStale: isStale)
                        .font(.system(size: 42, weight: .bold, design: .rounded).monospacedDigit())
                }
                if let endsAt = state.endsAt,
                   state.phase.isRunningPhase,
                   !state.isPaused,
                   endsAt > Date(), !isStale {
                    ProgressView(
                        timerInterval: endsAt.addingTimeInterval(
                            -TimeInterval(max(1, state.phaseDurationSeconds))
                        )...endsAt,
                        countsDown: false
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(Color(hex: state.accentHex))
                }
                PomodoroLiveActivityButtons(state: state, isStale: isStale,
                                            interactive: interactive)
            }
            .padding(14)
            .foregroundStyle(liveActivityForeground(backgroundHex: state.backgroundHex,
                                                    photo: state.photo))
            .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
            .liveActivityPhotoBackground(state.photo)
        }
    }
}

/// Dynamic Island pieces for the Pomodoro activity, shared by the
/// real island and the settings preview.
struct PomodoroDynamicIslandPieces {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false
    var interactive: Bool = true

    var expandedLeading: some View {
        PomodoroLiveActivityCharacter(state: state, isStale: isStale, size: 44)
    }

    var expandedCenter: some View {
        VStack(spacing: 2) {
            PomodoroTomatoLabel(
                text: state.effectivePhase(isStale: isStale).label,
                iconSize: 22)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
            if state.effectiveCompletedCount(isStale: isStale) > 0 {
                Text("\(state.effectiveCompletedCount(isStale: isStale))回終わり")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var expandedTrailing: some View {
        PomodoroLiveActivityTimer(state: state, isStale: isStale)
            .font(.title2.monospacedDigit().weight(.bold))
    }

    var expandedBottom: some View {
        PomodoroLiveActivityButtons(state: state, isStale: isStale,
                                    interactive: interactive)
    }

    /// 残り時間だけ shows nothing on the left; the widget
    /// must not wrap that empty side in a link, or the island
    /// keeps a blank region for it.
    var compactLeadingIsEmpty: Bool {
        state.dynamicIslandDisplay == .timeOnly
    }

    @ViewBuilder
    var compactLeading: some View {
        switch state.dynamicIslandDisplay {
        case .characterAndTime:
            PomodoroLiveActivityCharacter(state: state, isStale: isStale, size: 24)
        case .tomatoAndTime:
            TomatoIcon(size: 20)
        case .timeOnly:
            EmptyView()
        case .phaseAndTime:
            Text(state.effectivePhase(isStale: isStale).label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: dynamicIslandTextWidth(
                    state.effectivePhase(isStale: isStale).label,
                    textStyle: .subheadline, weight: .semibold),
                       alignment: .leading)
        case .iconOnly:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Color(hex: state.accentHex))
            } else {
                TomatoIcon(size: 20)
            }
        }
    }

    @ViewBuilder
    var compactTrailing: some View {
        if state.dynamicIslandDisplay == .iconOnly {
            EmptyView()
        } else if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .font(.subheadline.weight(.bold))
                .frame(width: 52)
        } else {
            PomodoroLiveActivityTimer(state: state, isStale: isStale)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .frame(width: 52)
        }
    }

    @ViewBuilder
    var minimal: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color(hex: state.accentHex))
        } else {
            TomatoIcon(size: 20)
        }
    }
}

// MARK: - Started site/task

extension StartedEntryLiveActivityAttributes.ContentState {
    /// Title honouring the hide-names setting.
    func displayTitle(kind: String) -> String {
        if appLockDisplay == .hide { return "ロック中" }
        if showsTaskNames ?? true { return title }
        return kind == "task" ? "タスク" : "サイト"
    }
}

struct StartedEntryLiveActivityCharacter: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var kind: String
    var size: CGFloat

    var body: some View {
        if state.showsCharacter {
            WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: false,
                size: size,
                accent: Color(hex: state.accentHex)
            )
        } else {
            Image(systemName: kind == "task" ? "checklist" : state.themeSymbol)
                .font(.system(size: size * 0.55, weight: .bold))
                .foregroundStyle(Color(hex: state.accentHex))
                .frame(width: size, height: size)
        }
    }
}

struct StartedEntryLiveActivityTimer: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var isStale: Bool = false

    var body: some View {
        if let endsAt = state.estimateEndsAt,
           endsAt > Date(), !isStale {
            Text(timerInterval: Date()...endsAt, countsDown: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            Text(state.startedAt, style: .timer)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

struct StartedEntryLiveActivityButtons: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var entryID: String
    var kind: String
    var interactive: Bool = true
    /// Lock Screen button size; nil keeps the standard look used
    /// in the expanded Dynamic Island.
    var buttonSize: RemainingLockButtonSize? = nil

    private var buttonHeight: CGFloat {
        switch buttonSize {
        case .small: return 32
        case .large: return 48
        default: return 40
        }
    }

    private var buttonFontSize: CGFloat? {
        switch buttonSize {
        case .small: return 14
        case .large: return 19
        default: return nil
        }
    }

    var body: some View {
        if state.appLockDisplay == .show {
            HStack(spacing: 8) {
                button(action: "complete", title: "完了", icon: "checkmark.circle.fill")
                button(action: "pause", title: "一時停止", icon: "pause.fill")
                button(action: "skip", title: "今日はやらない", icon: "moon.fill")
            }
        }
    }

    private func button(action: String, title: String, icon: String) -> some View {
        LiveActivityCapsuleButton(
            title: title, icon: icon, inkHex: state.inkHex,
            interactive: interactive, height: buttonHeight,
            fontSize: buttonFontSize,
            action: .started(entryID: entryID, action: action))
            .accessibilityLabel("\(state.displayTitle(kind: kind))を\(title)")
    }
}

/// Lock Screen content of a started site/task Live Activity.
struct StartedEntryLiveActivityLockContent: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var entryID: String
    var kind: String
    var isStale: Bool = false
    var interactive: Bool = true

    private var estimateText: String? {
        guard let estimate = state.estimateMinutes else { return nil }
        if isStale { return "目安\(estimate)分を過ぎています" }
        return "目安\(estimate)分"
    }

    /// Lock Screen sizes from the common display settings, the
    /// same choices remaining tasks use. The row count limits the
    /// lines under the title: 3 or more shows tag/estimate and
    /// memo, 2 drops the memo, 1 is the title only.
    private var titleFontSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 17
        case .standard: return 20
        case .large: return 24
        }
    }

    private var subFontSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 13
        case .standard: return 15
        case .large: return 17
        }
    }

    private var timerFontSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 32
        case .standard: return 38
        case .large: return 44
        }
    }

    private var characterSize: CGFloat {
        switch state.lockCharacterSize {
        case .none: return 0
        case .small: return 36
        case .standard: return 54
        case .large: return 72
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if characterSize > 0 {
                    StartedEntryLiveActivityCharacter(
                        state: state, kind: kind, size: characterSize)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.displayTitle(kind: kind))
                        .font(.system(size: titleFontSize)
                            .weight(.semibold))
                        .lineLimit(2)
                    if state.lockRows >= 2 {
                        HStack(spacing: 6) {
                            if state.appLockDisplay == .show, !state.tag.isEmpty {
                                Text(state.tag)
                            }
                            if state.appLockDisplay != .hide, let estimateText {
                                Text(estimateText)
                            }
                        }
                        .font(.system(size: subFontSize)
                            .weight(.semibold))
                        .opacity(0.88)
                        .lineLimit(1)
                    }
                    if state.lockRows >= 3,
                       (state.showsTaskNames ?? true), !state.memo.isEmpty {
                        Text(state.memo)
                            .font(.system(size: subFontSize))
                            .opacity(0.88)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if state.appLockDisplay != .hide {
                    VStack(alignment: .trailing, spacing: 2) {
                        StartedEntryLiveActivityTimer(state: state, isStale: isStale)
                            .font(.system(size: timerFontSize, weight: .bold, design: .rounded).monospacedDigit())
                        Text(state.estimateEndsAt != nil && !isStale
                             ? "目安まで" : "経過")
                            .font(.caption.weight(.semibold))
                            .opacity(0.88)
                    }
                }
            }
            StartedEntryLiveActivityButtons(
                state: state, entryID: entryID, kind: kind,
                interactive: interactive,
                buttonSize: state.lockButtonSize)
        }
        .padding(14)
        .foregroundStyle(liveActivityForeground(backgroundHex: state.backgroundHex,
                                                photo: state.photo))
        .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
        .liveActivityPhotoBackground(state.photo)
    }
}

/// Dynamic Island pieces for a started entry activity.
struct StartedEntryDynamicIslandPieces {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var entryID: String
    var kind: String
    var isStale: Bool = false
    var interactive: Bool = true

    var expandedLeading: some View {
        StartedEntryLiveActivityCharacter(state: state, kind: kind, size: 44)
    }

    var expandedCenter: some View {
        VStack(spacing: 2) {
            Text(state.displayTitle(kind: kind))
                .font(.title3.weight(.semibold))
                .lineLimit(2)
            if !state.tag.isEmpty {
                Text(state.tag)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    var expandedTrailing: some View {
        StartedEntryLiveActivityTimer(state: state, isStale: isStale)
            .font(.title2.monospacedDigit().weight(.bold))
    }

    var expandedBottom: some View {
        StartedEntryLiveActivityButtons(state: state, entryID: entryID,
                                        kind: kind, interactive: interactive)
    }

    /// Past the estimate, the shown items take the chosen
    /// overdue color (none by default, the previous look). The
    /// character keeps its own colors, like remaining tasks.
    private var overdueColor: Color? {
        guard state.appLockDisplay != .hide, state.isOverdue,
              let hex = state.overdueColor.hex else { return nil }
        return Color(hex: hex)
    }

    private var itemColor: Color {
        overdueColor ?? Color(hex: state.accentHex)
    }

    /// All left-side items off is the なし state; the widget
    /// must not wrap that empty side in a link, or the island
    /// keeps a blank region for it.
    var compactLeadingIsEmpty: Bool {
        state.leadingItems.isEmpty
    }

    @ViewBuilder
    var compactLeading: some View {
        // Combinable left-side items in icon, character, name
        // order, the same combination as remaining tasks. All
        // off is the なし state.
        if state.leadingItems.isEmpty {
            EmptyView()
        } else {
            DynamicIslandCompactLeading(
                iconSystemName: state.leadingItems.contains(.icon)
                    ? (state.appLockDisplay == .hide
                       ? "lock.fill"
                       : (kind == "task" ? "checklist" : state.themeSymbol))
                    : nil,
                iconColor: state.appLockDisplay == .hide
                    ? Color(hex: state.accentHex) : itemColor,
                character: state.leadingItems.contains(.character)
                    ? AnyView(StartedEntryLiveActivityCharacter(
                        state: state, kind: kind, size: 24))
                    : nil,
                name: state.leadingItems.contains(.name)
                    ? dynamicIslandName(
                        state.displayTitle(kind: kind),
                        limit: state.nameCharacterLimit)
                    : nil,
                nameColor: overdueColor ?? .white)
            .accessibilityLabel(state.displayTitle(kind: kind))
        }
    }

    @ViewBuilder
    var compactTrailing: some View {
        switch state.rightDisplay {
        case .none:
            EmptyView()
        case .count:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(width: DynamicIslandCompactLeading.iconWidth)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text("\(max(1, state.startedCount ?? 1))件")
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: dynamicIslandTextWidth(
                        "\(max(1, state.startedCount ?? 1))件",
                        textStyle: .subheadline, weight: .bold),
                           alignment: .trailing)
            }
        case .time:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 52)
            } else {
                StartedEntryLiveActivityTimer(state: state, isStale: isStale)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .frame(width: 52)
            }
        }
    }

    @ViewBuilder
    var minimal: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color(hex: state.accentHex))
        } else if state.leadingItems.contains(.icon) {
            Image(systemName: kind == "task" ? "checklist" : state.themeSymbol)
                .foregroundStyle(itemColor)
        } else {
            Text("\(max(1, state.startedCount ?? 1))")
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(itemColor)
        }
    }
}

// MARK: - Remaining tasks

extension RemainingLiveActivityAttributes.ContentState {
    var headerText: String {
        if appLockDisplay == .hide { return "ロック中" }
        if remainingCount == 0 { return "タスクはおしまい" }
        if isNearMode {
            return "直近\(nearCount ?? 0)件／全\(remainingCount)件"
        }
        return "未完了タスク \(remainingCount)件"
    }

    /// The large number beside the header: the near count in
    /// near mode (the header already spells out both counts),
    /// the total otherwise.
    var headlineCount: Int {
        isNearMode ? (nearCount ?? 0) : remainingCount
    }

    /// Count text for the compact Dynamic Island, following the
    /// chosen pattern. Near mode with 2 near of 3 incomplete
    /// reads 2/3件, 残2件, 残2 or 2 (or nothing for `none`);
    /// outside near mode it is the incomplete total, with 残
    /// added only for the two remaining patterns.
    /// Next shown task's start time for the 時間 right side,
    /// e.g. "9:00". Empty when no shown task has a start time.
    var compactTimeText: String {
        guard let start = displayTasks.compactMap(\.scheduledStartAt)
            .min() else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = Calendar.current.isDateInToday(start)
            ? "H:mm" : "M/d H:mm"
        return formatter.string(from: start)
    }

    var compactCountText: String {
        switch countDisplay {
        case .none:
            return ""
        case .time:
            return compactTimeText
        case .nearAndTotal:
            return isNearMode
                ? "\(nearCount ?? 0)/\(remainingCount)件"
                : "\(remainingCount)件"
        case .remainingNear:
            return "残\(headlineCount)件"
        case .remainingShort:
            return "残\(headlineCount)"
        case .numberOnly:
            return "\(headlineCount)"
        }
    }

    var compactLeadingTitle: String {
        if appLockDisplay == .hide { return "ロック中" }
        if remainingCount == 0 { return "おしまい" }
        if appLockDisplay == .countOnly { return "タスク" }
        if isNearMode, displayTasks.isEmpty { return "直近なし" }
        if !(showsTaskNames ?? true) { return "タスク1" }
        let title = displayTasks.first?.title ?? nextTitle
        return title.isEmpty ? "タスク" : title
    }
}

/// The next three incomplete tasks with start/pause, done (paw)
/// and skip-today (footprints) buttons.
struct RemainingLiveActivityTaskRows: View {
    var state: RemainingLiveActivityAttributes.ContentState
    /// Foreground for the skip button: the computed Lock Screen
    /// foreground there, and white in Dynamic Island.
    var skipForeground: Color
    var interactive: Bool = true
    /// Lock Screen sizes; the expanded Dynamic Island keeps the
    /// standard look.
    var textSize: RemainingLockTextSize = .standard
    var buttonSize: RemainingLockButtonSize = .standard
    /// Row cap for the expanded Dynamic Island, which keeps its
    /// three-row look regardless of the Lock Screen row count.
    var rowLimit: Int? = nil
    /// Height available to the rows on the Lock Screen. iOS caps
    /// a Lock Screen Live Activity at about 160pt; without this
    /// budget three standard rows plus the tomato/character bar
    /// overflowed and the third row was dropped. Rows scale down
    /// together so the chosen row count always fits.
    var heightBudget: CGFloat? = nil
    /// Expanded Dynamic Island metrics. The expanded island is
    /// at most 160pt tall in total, and the header row around
    /// the camera plus the Pomodoro button leave only about
    /// 106pt for the bottom region; standard rows scaled into
    /// that would shrink the title to about 8pt. Compact rows
    /// (13pt title, 24pt row) fit three rows plus the button
    /// at full size instead. The Lock Screen keeps the standard
    /// metrics and its chosen sizes.
    var compactRows: Bool = false

    private var shownTasks: [RemainingLiveActivityTask] {
        rowLimit.map { Array(state.displayTasks.prefix($0)) }
            ?? state.displayTasks
    }

    private var baseTitleFontSize: CGFloat {
        if compactRows { return 13 }
        switch textSize {
        case .small: return 13
        case .standard: return 15
        case .large: return 20
        }
    }

    private var baseCaptionFontSize: CGFloat {
        if compactRows { return 10.5 }
        switch textSize {
        case .small: return 11
        case .standard: return 12
        case .large: return 16
        }
    }

    private var baseButtonWidth: CGFloat {
        if compactRows { return 32 }
        switch buttonSize {
        case .small: return 34
        case .standard: return 40
        case .large: return 48
        }
    }

    private var baseButtonHeight: CGFloat {
        if compactRows { return 22 }
        switch buttonSize {
        case .small: return 28
        case .standard: return 32
        case .large: return 38
        }
    }

    private var baseButtonIconSize: CGFloat {
        if compactRows { return 12 }
        switch buttonSize {
        case .small: return 14
        case .standard: return 17
        case .large: return 20
        }
    }

    private var baseRowHeight: CGFloat {
        compactRows
            ? 24
            : max(baseButtonHeight + 2, baseTitleFontSize + 14)
    }

    private var baseRowSpacing: CGFloat { compactRows ? 2 : 4 }

    private var rowSpacing: CGFloat { baseRowSpacing * scale }

    /// 1 unless the rows would overflow the Lock Screen height
    /// budget, in which case everything shrinks in proportion
    /// and the chosen number of rows still shows.
    private var scale: CGFloat {
        guard let heightBudget, !shownTasks.isEmpty else { return 1 }
        let needed = baseRowHeight * CGFloat(shownTasks.count)
            + baseRowSpacing * CGFloat(shownTasks.count - 1)
        guard needed > heightBudget else { return 1 }
        return max(0.45, heightBudget / needed)
    }

    private var titleFontSize: CGFloat { baseTitleFontSize * scale }
    private var captionFontSize: CGFloat { baseCaptionFontSize * scale }
    private var buttonWidth: CGFloat { baseButtonWidth * scale }
    private var buttonHeight: CGFloat { baseButtonHeight * scale }
    private var buttonIconSize: CGFloat { baseButtonIconSize * scale }

    var body: some View {
        if state.appLockDisplay == .show, !state.displayTasks.isEmpty {
            VStack(spacing: rowSpacing) {
                ForEach(Array(shownTasks.enumerated()),
                        id: \.element.id) { index, task in
                    HStack(spacing: 6) {
                        if task.isOverdue() {
                            Text("超過")
                                .font(.system(size: captionFontSize)
                                    .weight(.bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.red, in: Capsule())
                                .fixedSize()
                                .accessibilityLabel("超過しています")
                        }
                        Text(displayTitle(task: task, index: index))
                            .font(.system(size: titleFontSize)
                                .weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let startText = startTimeText(task: task) {
                            Text(startText)
                                .font(.system(size: captionFontSize)
                                    .weight(.semibold))
                                .opacity(0.88)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Spacer(minLength: 4)
                        if task.id.hasPrefix("task-"),
                           !task.id.hasPrefix("task-future-") {
                            actionButton(task: task, index: index,
                                         action: task.startedAt == nil ? "start" : "pause")
                            actionButton(task: task, index: index, action: "done")
                            actionButton(task: task, index: index, action: "skip")
                        }
                    }
                    .frame(height: baseRowHeight * scale)
                }
            }
        }
    }

    private func displayTitle(task: RemainingLiveActivityTask, index: Int) -> String {
        (state.showsTaskNames ?? true) ? task.title : "タスク\(index + 1)"
    }

    /// "開始 9:00", with the date when it is not today, so an
    /// overdue task from yesterday does not read as this morning.
    private func startTimeText(task: RemainingLiveActivityTask) -> String? {
        guard let start = task.scheduledStartAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = Calendar.current.isDateInToday(start)
            ? "開始 H:mm" : "開始 M/d H:mm"
        return formatter.string(from: start)
    }

    private func actionButton(task: RemainingLiveActivityTask,
                              index: Int, action: String) -> some View {
        let isSkip = action == "skip"
        let icon: String
        let label: String
        switch action {
        case "start":
            icon = "play.fill"
            label = "\(displayTitle(task: task, index: index))を開始する"
        case "pause":
            icon = "pause.fill"
            label = "\(displayTitle(task: task, index: index))を一時停止する"
        case "done":
            icon = "pawprint.fill"
            label = "\(displayTitle(task: task, index: index))を済みにする"
        default:
            icon = "shoeprints.fill"
            label = "\(displayTitle(task: task, index: index))を今日はやらない"
        }
        return Group {
            #if MAIN_APP
            buttonContent(icon: icon, label: label, isSkip: isSkip)
            #else
            Button(intent: RemainingTaskLiveActivityIntent(
                entryID: task.id, action: action
            )) {
                buttonContent(icon: icon, label: label, isSkip: isSkip)
            }
            .buttonStyle(.plain)
            #endif
        }
    }

    private func buttonContent(icon: String, label: String,
                               isSkip: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: buttonIconSize, weight: .bold))
            .frame(width: buttonWidth, height: buttonHeight)
            .background(
                isSkip
                    ? Color(hex: state.inkHex).opacity(0.16)
                    : Color(hex: state.accentHex),
                in: Capsule()
            )
            .overlay {
                Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1)
            }
            .contentShape(Capsule())
            .foregroundStyle(isSkip ? skipForeground : Color.white)
            .accessibilityLabel(label)
    }
}

struct RemainingLiveActivityPomodoroButton: View {
    var state: RemainingLiveActivityAttributes.ContentState
    var interactive: Bool = true
    /// Lock Screen: a small tomato-only button at the edge, so
    /// three task rows fit. Dynamic Island keeps the full button.
    var compactIcon: Bool = false
    /// Height of the full labelled button; the expanded Dynamic
    /// Island passes a shorter one so three task rows plus this
    /// button fit its height.
    var fullButtonHeight: CGFloat = 36
    /// Label size for the full button; nil keeps the headline
    /// size. The expanded island passes a smaller one to match
    /// its shorter button.
    var fullButtonFontSize: CGFloat? = nil
    /// Preview override; nil reads the real Pomodoro state.
    var previewShowsButton: Bool? = nil

    private var nextAction: (action: String, title: String, icon: String)? {
        if let previewShowsButton {
            return previewShowsButton
                ? ("startFocus", "ポモドーロ開始", "play.fill") : nil
        }
        switch PomodoroStore.loadState().effective().phase {
        case .idle, .awaitingFocus:
            return ("startFocus", "ポモドーロ開始", "play.fill")
        case .awaitingBreak:
            return ("startBreak", "休憩する", "cup.and.saucer.fill")
        case .focus, .breakTime, .longBreak:
            return nil
        }
    }

    var body: some View {
        if state.appLockDisplay == .show, let nextAction {
            if compactIcon {
                Group {
                    #if MAIN_APP
                    tomatoLabel(title: nextAction.title)
                    #else
                    if interactive {
                        Button(intent: PomodoroLiveActivityIntent(
                            action: nextAction.action)) {
                            tomatoLabel(title: nextAction.title)
                        }
                    } else {
                        tomatoLabel(title: nextAction.title)
                    }
                    #endif
                }
                .buttonStyle(.plain)
            } else {
                LiveActivityCapsuleButton(
                    title: nextAction.title, icon: nextAction.icon,
                    inkHex: state.inkHex, interactive: interactive,
                    height: fullButtonHeight,
                    fontSize: fullButtonFontSize,
                    action: .pomodoro(nextAction.action))
            }
        }
    }

    private func tomatoLabel(title: String) -> some View {
        TomatoIcon(size: 22)
            .frame(width: 46, height: 28)
            .background(Color(hex: state.inkHex), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
            .contentShape(Capsule())
            .accessibilityLabel(title)
    }
}

/// Lock Screen content of the remaining-tasks Live Activity.
/// No header/count row (counts live in Dynamic Island): three
/// compact task rows, a tomato-only Pomodoro button at the left
/// edge, and the character small at the right edge.
struct RemainingLiveActivityLockContent: View {
    var state: RemainingLiveActivityAttributes.ContentState
    var interactive: Bool = true
    var previewShowsPomodoroButton: Bool? = nil

    private var showsRows: Bool {
        state.appLockDisplay == .show && !state.displayTasks.isEmpty
    }

    var body: some View {
        VStack(spacing: 4) {
            if showsRows {
                RemainingLiveActivityTaskRows(
                    state: state,
                    skipForeground: liveActivityForeground(
                        backgroundHex: state.backgroundHex, photo: state.photo),
                    interactive: interactive,
                    textSize: state.lockTextSize,
                    buttonSize: state.lockButtonSize,
                    // 160pt cap minus vertical padding (12), the
                    // spacing (4) and the tomato/character bar,
                    // so every chosen row fits.
                    heightBudget: 144 - bottomBarHeight
                )
                HStack(spacing: 8) {
                    RemainingLiveActivityPomodoroButton(
                        state: state, interactive: interactive,
                        compactIcon: true,
                        previewShowsButton: previewShowsPomodoroButton)
                    Spacer(minLength: 4)
                    character(size: lockCharacterSize(standard: 26))
                }
                .frame(height: bottomBarHeight)
            } else {
                HStack(spacing: 10) {
                    character(size: lockCharacterSize(standard: 42))
                    Text(state.headerText)
                        .font(.system(size: lockHeaderFontSize)
                            .weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if state.appLockDisplay != .hide {
                        Text("\(state.headlineCount)")
                            .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    }
                }
                HStack(spacing: 8) {
                    RemainingLiveActivityPomodoroButton(
                        state: state, interactive: interactive,
                        compactIcon: true,
                        previewShowsButton: previewShowsPomodoroButton)
                    Spacer(minLength: 4)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .foregroundStyle(liveActivityForeground(backgroundHex: state.backgroundHex,
                                                photo: state.photo))
        .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
        .liveActivityPhotoBackground(state.photo)
    }

    /// Height of the tomato/character bar under the rows; a
    /// large character makes it taller and leaves less room
    /// for the rows, which then scale down instead of dropping.
    private var bottomBarHeight: CGFloat {
        max(28, lockCharacterSize(standard: 26) * 1.1)
    }

    private var lockHeaderFontSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 17
        case .standard: return 20
        case .large: return 24
        }
    }

    /// Character size for the Lock Screen; なし hides it (and the
    /// paw fallback) entirely. The background photo placement is
    /// unchanged.
    private func lockCharacterSize(standard: CGFloat) -> CGFloat {
        state.lockCharacterSize.pointSize(standard: standard)
    }

    @ViewBuilder
    private func character(size: CGFloat) -> some View {
        if size <= 0 {
            EmptyView()
        } else if state.showsCharacter {
            WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: state.remainingCount == 0,
                size: size,
                accent: Color(hex: state.accentHex)
            )
        } else {
            Image(systemName: "pawprint.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Color(hex: state.accentHex))
        }
    }
}

/// Dynamic Island pieces for the remaining-tasks activity.
struct RemainingDynamicIslandPieces {
    var state: RemainingLiveActivityAttributes.ContentState
    var interactive: Bool = true
    var previewShowsPomodoroButton: Bool? = nil

    /// Any shown task past its start time or deadline. The
    /// compact and minimal items then take the chosen overdue
    /// color (light red by default, or no change), so the
    /// overdue state reads at a glance whichever combination
    /// of items is shown. The character keeps its own colors,
    /// and the lock-hidden presentation is unchanged.
    private var hasOverdueTask: Bool {
        state.appLockDisplay != .hide
            && state.displayTasks.contains { $0.isOverdue() }
    }

    /// The overdue color to apply, or nil to keep the usual
    /// colors (not overdue, or 色なし chosen).
    private var overdueColor: Color? {
        guard hasOverdueTask, let hex = state.overdueColor.hex
        else { return nil }
        return Color(hex: hex)
    }

    private var itemColor: Color {
        overdueColor ?? Color(hex: state.accentHex)
    }

    @ViewBuilder
    var expandedLeading: some View {
        // Kept within the camera row's height (about 37pt) so
        // the header does not eat into the bottom region: the
        // expanded island is at most 160pt tall in total.
        if state.showsCharacter {
            WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: state.remainingCount == 0,
                size: 32,
                accent: Color(hex: state.accentHex)
            )
        } else {
            Image(systemName: "pawprint.fill")
                .foregroundStyle(Color(hex: state.accentHex))
        }
    }

    var expandedCenter: some View {
        Text(state.headerText)
            .font(.headline.weight(.semibold))
            .lineLimit(1)
    }

    /// No count here: the center header already spells it out
    /// (直近2件／全5件), so a bare number at the right edge only
    /// read as a mystery digit.
    @ViewBuilder
    var expandedTrailing: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
        } else {
            EmptyView()
        }
    }

    var expandedBottom: some View {
        // The expanded island is at most 160pt tall in total.
        // The header row around the camera takes about 37pt and
        // the system insets and region spacing about 14pt, which
        // leaves about 109pt here. The previous layout asked for
        // 82 (rows) + 6 (spacing) + 30 (button) = 118pt, so the
        // Pomodoro button fell outside and never showed. Compact
        // rows are 24pt with 2pt spacing: 3 rows = 76pt, plus
        // 4pt spacing and a 26pt button = 106pt, which fits
        // with the 13pt title unscaled. The Lock Screen layout
        // is unchanged.
        VStack(spacing: 4) {
            RemainingLiveActivityTaskRows(state: state, skipForeground: .white,
                                          interactive: interactive,
                                          rowLimit: 3,
                                          heightBudget: 76,
                                          compactRows: true)
            RemainingLiveActivityPomodoroButton(
                state: state, interactive: interactive,
                fullButtonHeight: 26,
                fullButtonFontSize: 14,
                previewShowsButton: previewShowsPomodoroButton)
        }
    }

    /// Character item for the compact leading side. Character
    /// hidden falls back to the paw, unless the icon already
    /// shows it.
    private var compactCharacter: AnyView? {
        guard state.leadingItems.contains(.character) else { return nil }
        if state.showsCharacter {
            return AnyView(WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: state.remainingCount == 0,
                size: 24,
                accent: Color(hex: state.accentHex)))
        }
        guard !state.leadingItems.contains(.icon) else { return nil }
        return AnyView(Image(systemName: "pawprint.fill")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(itemColor))
    }

    /// All left-side items off is the なし state; the widget
    /// must not wrap that empty side in a link, or the island
    /// keeps a blank region for it.
    var compactLeadingIsEmpty: Bool {
        state.leadingItems.isEmpty
    }

    @ViewBuilder
    var compactLeading: some View {
        // Combinable left-side items, shown in icon, character,
        // task-name order. All off is the なし state.
        if state.leadingItems.isEmpty {
            EmptyView()
        } else {
            DynamicIslandCompactLeading(
                iconSystemName: state.leadingItems.contains(.icon)
                    ? (state.appLockDisplay == .hide
                       ? "lock.fill" : "pawprint.fill")
                    : nil,
                iconColor: state.appLockDisplay == .hide
                    ? Color(hex: state.accentHex) : itemColor,
                character: compactCharacter,
                name: state.leadingItems.contains(.name)
                    ? dynamicIslandName(
                        state.compactLeadingTitle,
                        limit: state.nameCharacterLimit)
                    : nil,
                nameColor: overdueColor ?? .white)
            .accessibilityLabel(state.remainingCount == 0
                                ? "タスクはおしまい"
                                : "次のタスク、\(state.compactLeadingTitle)")
        }
    }

    @ViewBuilder
    var compactTrailing: some View {
        if state.countDisplay == .none
            || (state.countDisplay == .time
                && state.compactTimeText.isEmpty) {
            EmptyView()
        } else if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .font(.subheadline.weight(.bold))
                .frame(width: DynamicIslandCompactLeading.iconWidth)
                .fixedSize(horizontal: true, vertical: false)
        } else {
            Text(state.compactCountText)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(overdueColor ?? .white)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: dynamicIslandTextWidth(
                    state.compactCountText,
                    textStyle: .subheadline, weight: .bold),
                       alignment: .trailing)
        }
    }

    @ViewBuilder
    var minimal: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(hex: state.accentHex))
        } else if state.leadingItems.contains(.icon) {
            Image(systemName: "pawprint.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(itemColor)
        } else {
            Text("\(state.headlineCount)")
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(itemColor)
        }
    }
}
#endif
