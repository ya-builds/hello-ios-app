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
/// count from the left. No ellipsis is added: the chosen count
/// is the number of characters shown, and an extra ellipsis
/// glyph only made the system truncate one character earlier.
func dynamicIslandName(_ title: String, limit: Int) -> String {
    let limit = min(max(limit, 1), 10)
    guard title.count > limit else { return title }
    return String(title.prefix(limit))
}

/// Compact Dynamic Island name, shared by the started-entry
/// and remaining-tasks islands.
///
/// The compact leading region the system grants is limited
/// (about 110pt beside the camera on current devices), so a
/// fixed footnote size truncated a 10-character name to 6-8
/// characters even with no width specified. The font therefore
/// shrinks with the character count so the chosen count fits
/// the region, and the text is fixed horizontally so SwiftUI
/// does not truncate it first. `reservedWidth` is the space
/// the icon / character items beside the name take.
struct DynamicIslandCompactName: View {
    let text: String
    var color: Color = .white
    var reservedWidth: CGFloat = 0

    private var fontSize: CGFloat {
        let count = max(1, text.count)
        // Full-width characters are about one em wide; digits
        // and Latin letters are narrower, so this is the safe
        // side. 118pt is the usable leading width observed on
        // device; keep a small margin.
        let available = max(40, 118 - reservedWidth)
        return min(13, available / CGFloat(count))
    }

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// Compact Dynamic Island leading side, shared by the
/// started-entry and remaining-tasks islands: the combinable
/// icon, character and name items. Width is left to the
/// system; the name length follows the character-count
/// setting only.
/// Fixed text with the %1...%B format expanded, shared by the
/// left and right sides and by remaining and started entries.
/// Templates carrying a value that changes with time (elapsed
/// time, overdue) tick once a second; the rest render once.
struct DynamicIslandFixedTextView: View {
    var template: String
    var color: Color = .white
    var needsTicking: Bool = false
    /// Compact leading side only: draw as a plain one-line
    /// text instead of through the clipped-title layout, so
    /// the small island never depends on that custom layout
    /// for its left side. The text keeps its natural finite
    /// width and is clipped where the region runs out, with
    /// no ellipsis, as before; a very long text can push the
    /// name beside it further than the clipped layout did.
    /// The right side and minimal keep the clipped layout.
    var plainCompact: Bool = false
    var values: (Date) -> LiveActivityFixedTextValues

    var body: some View {
        if needsTicking {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                text(at: context.date)
            }
        } else {
            text(at: Date())
        }
    }

    @ViewBuilder
    private func text(at date: Date) -> some View {
        let expanded = LiveActivityFixedTextFormat.expand(
            template, values: values(date))
        if plainCompact {
            Text(expanded)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .clipped()
        } else {
            Text(expanded)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .surfaceTitleClipped()
        }
    }

    /// Diagnostic metadata for the compact leading fixed
    /// text: whether the expansion is empty, its character
    /// count, and whether it ticks. The string itself is
    /// never recorded.
    var compactDiagnosticSummary: String {
        let expanded = LiveActivityFixedTextFormat.expand(
            template, values: values(Date()))
        return "固定左空=\(expanded.isEmpty ? "あり" : "なし")"
            + "/固定左文字数=\(expanded.count)"
            + "/固定左刻む=\(needsTicking ? "あり" : "なし")"
    }
}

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
    /// Fixed-text item, already expanded, nil when it is off.
    /// No length limit; a long text is truncated by the island.
    var fixedTextView: AnyView? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let iconSystemName {
                Image(systemName: iconSystemName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(iconColor)
            }
            if let character {
                character
            }
            if let fixedTextView {
                fixedTextView
            }
            if let name {
                DynamicIslandCompactName(
                    text: name, color: nameColor,
                    reservedWidth: (iconSystemName == nil ? 0 : 24)
                        + (character == nil ? 0 : 32))
            }
        }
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
/// The accessory / scarf overlay mirrors the app portrait's
/// dress-up choices (`BearFigure` in the app target) in the
/// same 100x110 design box, so the real widget character wears
/// what the settings preview shows. Callers that do not pass an
/// accessory (the Live Activities, whose content states carry
/// no accessory, and their small compact sizes) keep the plain
/// character as before.
struct WidgetCharacterFace: View {
    var characterID: String = "bear"
    var sleeping: Bool = false
    var size: CGFloat = 56
    var accent: Color = .pink
    /// Accessory id ("season", "flower", "hat", "ribbon",
    /// "scarf", "starPin", "glasses", "bag", "flowerCrown",
    /// "none"), as chosen in the app.
    var accessoryID: String = "none"
    /// Scarf colour id ("theme", "red", ...), as chosen in
    /// the app.
    var scarfColorID: String = "theme"
    /// Theme colour id, resolving the scarf's "theme" colour
    /// and the hat colour the same way the app does.
    var themeColorRaw: String = "teal"

    private var u: CGFloat { size / 100 }

    private var themeColor: Color {
        switch themeColorRaw {
        case "pink": return .pink
        case "orange": return .orange
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "pastelPink": return Color(red: 0.96, green: 0.62, blue: 0.75)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "lavender": return Color(red: 0.70, green: 0.62, blue: 0.95)
        case "pastelYellow": return Color(red: 0.95, green: 0.80, blue: 0.35)
        case "strawberry": return Color(red: 0.94, green: 0.38, blue: 0.52)
        case "skySoda": return Color(red: 0.30, green: 0.72, blue: 0.92)
        case "cocoa": return Color(red: 0.55, green: 0.36, blue: 0.24)
        case "grapeSoda": return Color(red: 0.58, green: 0.42, blue: 0.88)
        default: return .teal
        }
    }

    private var scarfColor: Color {
        switch scarfColorID {
        case "red": return .red
        case "pink": return .pink
        case "blue": return .blue
        case "yellow": return .yellow
        case "lavender": return Color(red: 0.72, green: 0.62, blue: 0.95)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "strawberry": return Color(red: 0.98, green: 0.62, blue: 0.72)
        default: return themeColor
        }
    }

    var body: some View {
        ZStack {
            CharacterFigureView(character: characterID, size: size, sleeping: sleeping)
            accessoryOverlay
        }
        .frame(width: size * 1.12, height: size * 1.1)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var accessoryOverlay: some View {
        switch accessoryID {
        case "hat":
            Image(systemName: "graduationcap.fill")
                .font(.system(size: 34 * u))
                .foregroundStyle(themeColor)
                .offset(y: -40 * u)
        case "flower":
            Image(systemName: "camera.macro")
                .font(.system(size: 27 * u))
                .foregroundStyle(.pink)
                .offset(x: 34 * u, y: -34 * u)
        case "scarf":
            Capsule().fill(scarfColor)
                .frame(width: 46 * u, height: 13 * u)
                .offset(y: 32 * u)
        case "ribbon":
            Image(systemName: "bowtie")
                .font(.system(size: 36 * u, weight: .bold))
                .foregroundStyle(.pink)
                .offset(x: 26 * u, y: -38 * u)
        case "starPin":
            Image(systemName: "star.fill")
                .font(.system(size: 27 * u, weight: .bold))
                .foregroundStyle(.yellow)
                .offset(x: 34 * u, y: -28 * u)
        case "glasses":
            HStack(spacing: 8 * u) {
                Circle().stroke(Color.brown, lineWidth: 4 * u)
                    .frame(width: 27 * u, height: 27 * u)
                Circle().stroke(Color.brown, lineWidth: 4 * u)
                    .frame(width: 27 * u, height: 27 * u)
            }
            .offset(y: -8 * u)
        case "bag":
            Image(systemName: "handbag.fill")
                .font(.system(size: 34 * u))
                .foregroundStyle(.purple)
                .offset(x: 42 * u, y: 42 * u)
        case "flowerCrown":
            HStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { _ in
                    Image(systemName: "camera.macro")
                        .font(.system(size: 20 * u))
                        .foregroundStyle(.pink)
                }
            }
            .offset(y: -42 * u)
        case "none":
            EmptyView()
        default:
            // "season": follow the month, as in the app.
            switch Calendar.current.component(.month, from: Date()) {
            case 12, 1, 2:
                Capsule().fill(scarfColor)
                    .frame(width: 46 * u, height: 13 * u)
                    .offset(y: 32 * u)
            case 3, 4, 5:
                Image(systemName: "camera.macro")
                    .font(.system(size: 25 * u))
                    .foregroundStyle(.pink)
                    .offset(x: 34 * u, y: -34 * u)
            case 6, 7, 8:
                Image(systemName: "leaf.fill")
                    .font(.system(size: 25 * u))
                    .foregroundStyle(.green)
                    .offset(x: 34 * u, y: -34 * u)
            default:
                Image(systemName: "leaf.fill")
                    .font(.system(size: 25 * u))
                    .foregroundStyle(.orange)
                    .offset(x: 34 * u, y: -34 * u)
            }
        }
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

/// Button row that always reports a finite size.
///
/// The capsule labels use `maxWidth: .infinity` so the
/// buttons share the Lock Screen width equally. In the
/// expanded Dynamic Island the bottom region may be
/// proposed no width at all, and a plain HStack then
/// reports the infinity back, which can leave the whole
/// island blank. This row instead divides a finite
/// proposed width equally, and with no usable proposal
/// falls back to the buttons' own ideal widths. No fixed
/// width is introduced: every bound comes from the
/// proposal or from the buttons themselves. The Lock
/// Screen, which proposes a finite width, keeps the
/// equal-share look as before.
struct LiveActivityFiniteButtonRow: Layout {
    var spacing: CGFloat = 8

    private func finite(_ value: CGFloat?) -> CGFloat? {
        value.flatMap { $0.isFinite ? max(0, $0) : nil }
    }

    private func widths(
        proposal: ProposedViewSize, subviews: Subviews
    ) -> [CGFloat] {
        guard !subviews.isEmpty else { return [] }
        let gaps = spacing * CGFloat(subviews.count - 1)
        if let proposed = finite(proposal.width) {
            let each = max(0, (proposed - gaps)
                / CGFloat(subviews.count))
            return Array(repeating: each, count: subviews.count)
        }
        return subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified).width
            return ideal.isFinite ? max(0, ideal) : 0
        }
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let widths = widths(proposal: proposal, subviews: subviews)
        guard !widths.isEmpty else { return .zero }
        let gaps = spacing * CGFloat(widths.count - 1)
        let height = zip(subviews, widths).map { subview, width in
            let size = subview.sizeThatFits(
                ProposedViewSize(width: width, height: nil))
            return size.height.isFinite ? max(0, size.height) : 0
        }.max() ?? 0
        return CGSize(
            width: widths.reduce(0, +) + gaps,
            height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let widths = widths(proposal: proposal, subviews: subviews)
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                proposal: ProposedViewSize(
                    width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

struct LiveActivityCapsuleButton: View {
    let title: String
    let icon: String
    let inkHex: String
    let interactive: Bool
    var height: CGFloat = 40
    var fontSize: CGFloat? = nil
    /// Row-action colour (teal/orange/green, or pale for the
    /// extra action); nil keeps the theme ink, as the
    /// Pomodoro button does.
    var backgroundColor: Color? = nil
    var foregroundColor: Color = .white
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
        .foregroundStyle(foregroundColor)
        .background(backgroundColor ?? Color(hex: inkHex),
                    in: Capsule())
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
    /// The timer state advanced to `date` with the auto-start
    /// snapshot carried in the content, the same transition
    /// `PomodoroState.effective` applies in the app.
    func effectiveState(at date: Date = Date()) -> PomodoroState {
        var settings = PomodoroSettings()
        settings.autoStartBreakAfterFocus =
            autoStartBreakAfterFocus ?? false
        settings.autoStartFocusAfterBreak =
            autoStartFocusAfterBreak ?? false
        settings.focusMinutes = focusMinutes ?? settings.focusMinutes
        settings.breakMinutes = breakMinutes ?? settings.breakMinutes
        settings.longBreakEvery =
            longBreakEvery ?? settings.longBreakEvery
        settings.longBreakMinutes =
            longBreakMinutes ?? settings.longBreakMinutes
        return PomodoroState(
            phase: phase,
            startedAt: startedAt,
            endsAt: endsAt,
            pausedRemainingSeconds: pausedRemainingSeconds,
            phaseDurationSeconds: phaseDurationSeconds,
            completedFocusCount: completedFocusCount
        ).effective(at: date, settings: settings)
    }

    // The clock decides, not the stale flag: iOS may redraw
    // the activity after the phase end without having marked
    // it stale yet, and the label must already show the
    // auto-started phase then. `isStale` stays in the
    // signature for the previews that pass it.
    func effectivePhase(isStale: Bool) -> PomodoroPhase {
        _ = isStale
        return effectiveState().phase
    }

    func effectiveCompletedCount(isStale: Bool) -> Int {
        _ = isStale
        return effectiveState().completedFocusCount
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

/// A system-ticking time text (timer interval / timer
/// style) laid over a hidden plain-text copy that alone
/// decides the size.
///
/// The ticking text has no finite ideal size: measured
/// without a proposed width it can come back non-finite,
/// and a stack that also contains a finite hidden copy
/// still reports the larger (non-finite) size, so the
/// running timer was placed at width zero and its height
/// pushed the buttons below it out of the Lock Screen
/// cap, while the paused plain text showed. As an
/// overlay the ticking text is proposed exactly the
/// hidden copy's size and cannot change it, in width or
/// height. The sizing text is the widest the ticking
/// text will get (see the callers), so a digit boundary
/// (9:59 to 10:00, or an elapsed time growing) cannot
/// outgrow it; no fixed width is introduced.
struct LiveActivityTimerText<Content: View>: View {
    var sizingText: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Text(sizingText)
            .lineLimit(1)
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .trailing) {
                content()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
    }
}

struct PomodoroLiveActivityTimer: View {
    var state: PomodoroLiveActivityAttributes.ContentState
    var isStale: Bool = false

    /// Remaining time as the timer-interval text shows
    /// it, hours included, for the hidden sizing copy.
    private static func remainingText(seconds: Int) -> String {
        let value = max(0, seconds)
        if value >= 3600 {
            return String(
                format: "%d:%02d:%02d",
                value / 3600, (value % 3600) / 60, value % 60)
        }
        return PomodoroStore.formatRemaining(value)
    }

    var body: some View {
        let effective = state.effectiveState()
        if effective.phase.isRunningPhase,
           !effective.isPaused, let endsAt = effective.endsAt,
           endsAt > Date() {
            // Size to the whole phase (or the remaining
            // time, if it is somehow longer): the remaining
            // time only shrinks from there, so the width
            // already fits every digit boundary below it
            // and the row does not change width as it ticks.
            LiveActivityTimerText(
                sizingText: Self.remainingText(
                    seconds: max(
                        effective.phaseDurationSeconds,
                        Int(endsAt.timeIntervalSinceNow
                            .rounded(.up))))
            ) {
                Text(timerInterval: Date()...endsAt,
                     countsDown: true)
            }
        } else if let paused = effective.pausedRemainingSeconds {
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
    /// Button height, shrunk by the Lock Screen content
    /// when the character is large (see its height
    /// budget). The expanded island keeps the standard.
    var height: CGFloat = 40

    var body: some View {
        if state.appLockDisplay == .show {
            LiveActivityFiniteButtonRow(spacing: 8) {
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
                    button(action: "startFocus", title: "始める", icon: "play.fill")
                }
            }
        }
    }

    private func button(action: String, title: String, icon: String) -> some View {
        LiveActivityCapsuleButton(
            title: title, icon: icon, inkHex: state.inkHex,
            interactive: interactive, height: height,
            action: .pomodoro(action))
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

    /// Height budget, the same idea as the remaining-tasks
    /// rows: the standard character fits the Lock Screen
    /// cap as before (scale 1, unchanged), and a larger
    /// character shrinks the spacing, padding, timer and
    /// buttons in proportion so the buttons are not
    /// clipped off the bottom. Derived from the existing
    /// metrics only; no new size values.
    private var heightScale: CGFloat {
        let standard: CGFloat = 54
        let fixed: CGFloat = 14 + 14 + 10 + 10 + 40
        let needed = fixed + max(characterSize, standard)
        let standardNeeded = fixed + standard
        guard needed > standardNeeded else { return 1 }
        return standardNeeded / needed
    }

    /// Phase advanced by the clock with the auto-start
    /// snapshot in the content, for the progress bar.
    private var effectiveState: PomodoroState {
        state.effectiveState()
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
            VStack(spacing: 10 * heightScale) {
                SurfaceTitlePriorityRow(spacing: 12) {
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
                        if effectiveState.isPaused {
                            Text("停止中")
                                .font(.subheadline.weight(.semibold))
                                .opacity(0.88)
                        }
                    }
                  }
                } trailing: {
                    PomodoroLiveActivityTimer(state: state, isStale: isStale)
                        .font(.system(size: 42 * heightScale, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                }
                if let endsAt = effectiveState.endsAt,
                   effectiveState.phase.isRunningPhase,
                   !effectiveState.isPaused,
                   endsAt > Date() {
                    ProgressView(
                        timerInterval: endsAt.addingTimeInterval(
                            -TimeInterval(max(1, effectiveState.phaseDurationSeconds))
                        )...endsAt,
                        countsDown: false
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(Color(hex: state.accentHex))
                }
                PomodoroLiveActivityButtons(
                    state: state, isStale: isStale,
                    interactive: interactive,
                    height: 40 * heightScale)
            }
            .padding(14 * heightScale)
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
        } else {
            PomodoroLiveActivityTimer(state: state, isStale: isStale)
                .font(.subheadline.monospacedDigit().weight(.bold))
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

    /// Widest elapsed text below the next hour digit: the
    /// elapsed time only grows, so sizing to the current
    /// value would be outgrown at 9:59 to 10:00 and again
    /// at 59:59 to 1:00:00. Minutes and seconds are
    /// already two digits in the timer style, so the
    /// sizing copy pads the leading field to the width
    /// it reaches just before the next hour digit. Past
    /// ten hours the hour field keeps its current digit
    /// count, padded the same way.
    private var sizingText: String {
        let elapsed = max(
            0, Int(Date().timeIntervalSince(state.startedAt)))
        if elapsed < 3600 {
            return "00:00"
        }
        let hourDigits = String(elapsed / 3600).count
        return String(repeating: "0", count: hourDigits)
            + ":00:00"
    }

    /// Always the elapsed time, whether or not an estimate is
    /// set and whether it has passed.
    var body: some View {
        LiveActivityTimerText(sizingText: sizingText) {
            Text(state.startedAt, style: .timer)
        }
    }
}

/// The "1/3 ›" cycle button under the elapsed timer, to the
/// left of 経過 on the Lock Screen. In the settings preview it
/// is shown but does not cycle.
struct StartedEntrySwitchButton: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var interactive: Bool = true
    var foreground: Color

    var body: some View {
        if state.appLockDisplay == .show,
           let switchText = state.switchText {
            Group {
                #if MAIN_APP
                label(switchText)
                #else
                if interactive {
                    Button(intent: StartedEntryCycleLiveActivityIntent()) {
                        label(switchText)
                    }
                    .buttonStyle(.plain)
                } else {
                    label(switchText)
                }
                #endif
            }
            .accessibilityLabel(
                "開始中の表示を切り替える、\(state.selectedIndex + 1)/\(state.allItems.count)")
        }
    }

    private func label(_ switchText: String) -> some View {
        Text(switchText)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(foreground.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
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
    /// Expanded Dynamic Island cap, so the large size still fits.
    var maxButtonHeight: CGFloat? = nil

    private var buttonHeight: CGFloat {
        let height: CGFloat = switch buttonSize {
        case .small: 32
        case .large: 48
        default: 40
        }
        return maxButtonHeight.map { min(height, $0) } ?? height
    }

    private var buttonFontSize: CGFloat? {
        switch buttonSize {
        case .small: return 14
        case .large: return 19
        default: return nil
        }
    }

    private var effectiveEntryID: String {
        state.selectedEntryID ?? entryID
    }

    private var effectiveKind: String {
        state.items == nil ? kind : state.selectedItem.kind
    }

    /// Same judgement as the widget rows: 済み always,
    /// 一時停止 only when its setting is on (otherwise the
    /// 開始中 label), one extra slot. Sites get no pause.
    private var slots: [PhoneWidgetRowSlot] {
        phoneWidgetRowButtons(
            kind: effectiveKind,
            canPostponeToTomorrow:
                state.selectedItem.canPostponeToTomorrow,
            started: true, displayOnly: false,
            showsPause: state.showsPause,
            additional: state.additionalAction).slots
    }

    /// Past the selected entry's estimate, pause takes the
    /// started kind's 超過の色; 色なし keeps orange.
    private var overdueColor: Color? {
        let item = state.selectedItem
        guard let estimate = item.estimateMinutes, estimate > 0,
              item.startedAt.addingTimeInterval(
                TimeInterval(estimate * 60)) <= Date(),
              let hex = state.overdueColor.hex else { return nil }
        return Color(hex: hex)
    }

    var body: some View {
        if state.appLockDisplay == .show {
            LiveActivityFiniteButtonRow(spacing: 8) {
                ForEach(Array(slots.enumerated()),
                        id: \.offset) { _, slot in
                    switch slot {
                    case .startedLabel:
                        startedLabel
                    case .action(let action):
                        button(action: action)
                    }
                }
            }
        }
    }

    /// Static 開始中 capsule in the pause button's place for a
    /// started site, same size and colours as the buttons.
    private var startedLabel: some View {
        Text("開始中")
            .font(buttonFontSize.map { Font.system(size: $0).weight(.bold) }
                  ?? .headline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .frame(height: buttonHeight)
            .foregroundStyle(Color.white)
            .background(Color(hex: state.inkHex), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
            .accessibilityLabel("\(state.displayTitle(kind: effectiveKind))は開始中です")
    }

    private func button(action: PhoneWidgetRowAction) -> some View {
        let title: String = switch action {
        case .done: "済み"
        case .pause: "一時停止"
        case .skip: SkipActionWording.title
        case .tomorrow: "明日にする"
        case .start: "開始"
        }
        // The handler's long-standing name for done.
        let raw = action == .done ? "complete" : action.rawValue
        let color = action.widgetColor(overdueColor: overdueColor)
        return LiveActivityCapsuleButton(
            title: title, icon: action.symbolName,
            inkHex: state.inkHex,
            interactive: interactive, height: buttonHeight,
            fontSize: buttonFontSize,
            // Extra action stays pale, like the widget.
            backgroundColor: color ?? Color.white.opacity(0.18),
            action: .started(entryID: effectiveEntryID, action: raw))
            .accessibilityLabel(
                "\(state.displayTitle(kind: effectiveKind))を\(action.accessibilityVerb)")
    }
}

/// Lock Screen content of the started-entry Live Activity:
/// one entry large, with the cycle button when several are
/// started. Content items and sizes follow the common display
/// settings, shared with the expanded Dynamic Island.
struct StartedEntryLiveActivityLockContent: View {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var entryID: String
    var kind: String
    var isStale: Bool = false
    var interactive: Bool = true

    private var effectiveKind: String {
        state.items == nil ? kind : state.selectedItem.kind
    }

    private var foreground: Color {
        liveActivityForeground(
            backgroundHex: state.backgroundHex, photo: state.photo)
    }

    private var estimateText: String? {
        guard state.displayContent.contains(.estimate),
              let estimate = state.estimateMinutes else { return nil }
        if isStale && state.isOverdue {
            return "目安\(estimate)分を過ぎています"
        }
        return "目安\(estimate)分"
    }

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

    /// Past the estimate, the title takes the chosen 超過の色
    /// (the same common setting as Dynamic Island and the
    /// widget); nil keeps the usual colour.
    private var overdueTitleColor: Color? {
        guard state.appLockDisplay == .show, state.isOverdue,
              let hex = state.overdueColor.hex else { return nil }
        return Color(hex: hex)
    }

    var body: some View {
        VStack(spacing: 10) {
            SurfaceTitlePriorityRow(spacing: 12, alignment: .top) {
              HStack(alignment: .top, spacing: 12) {
                if characterSize > 0 {
                    StartedEntryLiveActivityCharacter(
                        state: state, kind: effectiveKind,
                        size: characterSize)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.displayTitle(kind: effectiveKind))
                        .font(.system(size: titleFontSize)
                            .weight(.semibold))
                        .foregroundStyle(
                            overdueTitleColor ?? foreground)
                        .lineLimit(2)
                        .surfaceTitleClipped()
                    if showsSubLine {
                        HStack(spacing: 6) {
                            if state.displayContent.contains(.tag),
                               state.appLockDisplay == .show,
                               !state.tag.isEmpty {
                                Text(state.tag).lineLimit(1)
                            }
                            if let estimateText {
                                Text(estimateText).lineLimit(1)
                            }
                        }
                        .font(.system(size: subFontSize)
                            .weight(.semibold))
                        .opacity(0.88)
                    }
                    if state.displayContent.contains(.memo),
                       (state.showsTaskNames ?? true),
                       !state.memo.isEmpty {
                        Text(state.memo)
                            .font(.system(size: subFontSize))
                            .opacity(0.88)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
              }
            } trailing: {
                if showsTimerColumn {
                    VStack(alignment: .trailing, spacing: 2) {
                        if showsTimer {
                            StartedEntryLiveActivityTimer(
                                state: state, isStale: isStale)
                                .font(.system(
                                    size: timerFontSize, weight: .bold,
                                    design: .rounded).monospacedDigit())
                                .foregroundStyle(
                                    overdueTitleColor ?? foreground)
                        }
                        HStack(spacing: 6) {
                            StartedEntrySwitchButton(
                                state: state, interactive: interactive,
                                foreground: foreground)
                            if showsTimer {
                                Text("経過")
                                    .font(.caption.weight(.semibold))
                                    .opacity(0.88)
                            }
                        }
                    }
                }
            }
            StartedEntryLiveActivityButtons(
                state: state, entryID: entryID, kind: kind,
                interactive: interactive,
                buttonSize: state.lockButtonSize)
        }
        .padding(14)
        .foregroundStyle(foreground)
        .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
        .liveActivityPhotoBackground(state.photo)
    }

    private var showsSubLine: Bool {
        (state.displayContent.contains(.tag)
            && state.appLockDisplay == .show && !state.tag.isEmpty)
            || estimateText != nil
    }

    private var showsTimer: Bool {
        state.displayContent.contains(.time)
            && state.appLockDisplay != .hide
    }

    /// The timer column also carries the "1/3 ›" switch, so it
    /// stays when the time item is off but several entries are
    /// started (the switch alone, with no timer or 経過).
    private var showsTimerColumn: Bool {
        showsTimer
            || (state.appLockDisplay == .show
                && state.switchText != nil)
    }
}

/// Dynamic Island pieces for a started entry activity.
struct StartedEntryDynamicIslandPieces {
    var state: StartedEntryLiveActivityAttributes.ContentState
    var entryID: String
    var kind: String
    var isStale: Bool = false
    var interactive: Bool = true

    private var effectiveKind: String {
        state.items == nil ? kind : state.selectedItem.kind
    }

    /// Expanded sizes follow the same settings as the Lock
    /// Screen, capped so everything fits the island height.
    private var expandedTitleSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 16
        case .standard: return 19
        case .large: return 22
        }
    }

    private var expandedSubSize: CGFloat {
        switch state.lockTextSize {
        case .small: return 11
        case .standard: return 12
        case .large: return 14
        }
    }

    private var expandedCharacterSize: CGFloat {
        switch state.lockCharacterSize {
        case .none: return 0
        case .small: return 32
        case .standard: return 44
        case .large: return 52
        }
    }

    @ViewBuilder
    var expandedLeading: some View {
        if expandedCharacterSize > 0 {
            StartedEntryLiveActivityCharacter(
                state: state, kind: effectiveKind,
                size: expandedCharacterSize)
        }
    }

    var expandedCenter: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.displayTitle(kind: effectiveKind))
                .font(.system(size: expandedTitleSize)
                    .weight(.semibold))
                .foregroundStyle(overdueColor ?? .white)
                .lineLimit(1)
                .surfaceTitleClipped()
            if showsExpandedSubLine {
                HStack(spacing: 6) {
                    if state.displayContent.contains(.tag),
                       state.appLockDisplay == .show,
                       !state.tag.isEmpty {
                        Text(state.tag).lineLimit(1)
                    }
                    if state.displayContent.contains(.estimate),
                       let estimate = state.estimateMinutes {
                        Text("目安\(estimate)分").lineLimit(1)
                    }
                }
                .font(.system(size: expandedSubSize))
                .foregroundStyle(.secondary)
            }
            if state.displayContent.contains(.memo),
               (state.showsTaskNames ?? true), !state.memo.isEmpty {
                Text(state.memo)
                    .font(.system(size: expandedSubSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var showsExpandedSubLine: Bool {
        (state.displayContent.contains(.tag)
            && state.appLockDisplay == .show && !state.tag.isEmpty)
            || (state.displayContent.contains(.estimate)
                && state.estimateMinutes != nil)
    }

    @ViewBuilder
    var expandedTrailing: some View {
        if showsExpandedTimer || showsExpandedSwitch {
            VStack(alignment: .trailing, spacing: 2) {
                if showsExpandedTimer {
                    StartedEntryLiveActivityTimer(
                        state: state, isStale: isStale)
                        .font(.system(
                            size: expandedTitleSize + 3, weight: .bold,
                            design: .rounded).monospacedDigit())
                        .foregroundStyle(overdueColor ?? .white)
                }
                StartedEntrySwitchButton(
                    state: state, interactive: interactive,
                    foreground: .white)
            }
        }
    }

    private var showsExpandedTimer: Bool {
        state.displayContent.contains(.time)
            && state.appLockDisplay != .hide
    }

    /// Same as the Lock Screen: the switch stays reachable
    /// under where the timer sits even when the time item
    /// is off.
    private var showsExpandedSwitch: Bool {
        state.appLockDisplay == .show && state.switchText != nil
    }

    var expandedBottom: some View {
        StartedEntryLiveActivityButtons(
            state: state, entryID: entryID, kind: kind,
            interactive: interactive,
            buttonSize: state.lockButtonSize,
            maxButtonHeight: 40)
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
                       : (effectiveKind == "task" ? "checklist" : state.themeSymbol))
                    : nil,
                iconColor: state.appLockDisplay == .hide
                    ? Color(hex: state.accentHex) : itemColor,
                character: state.leadingItems.contains(.character)
                    ? AnyView(StartedEntryLiveActivityCharacter(
                        state: state, kind: effectiveKind, size: 24))
                    : nil,
                name: state.leadingItems.contains(.name)
                    ? dynamicIslandName(
                        state.displayTitle(kind: effectiveKind),
                        limit: state.nameCharacterLimit)
                    : nil,
                nameColor: overdueColor ?? .white,
                fixedTextView: state.leadingItems.contains(.fixedText)
                    && state.appLockDisplay != .hide
                    ? AnyView(fixedTextView(
                        template: state.effectiveFixedText,
                        plainCompact: true))
                    : nil)
            .accessibilityLabel(state.displayTitle(kind: effectiveKind))
        }
    }

    /// This kind's count pattern: started count over the shared
    /// denominator, so starting an entry keeps "1/3件" as it was.
    private var compactCountText: String {
        let started = max(1, state.startedCount ?? state.allItems.count)
        let total = max(state.totalCount ?? started, started)
        switch state.countDisplay {
        case .nearAndTotal: return "\(started)/\(total)件"
        case .plainCount: return "\(started)件"
        case .remainingNear: return "残\(started)件"
        case .remainingShort: return "残\(started)"
        case .numberOnly, .none, .time: return "\(started)"
        }
    }

    /// Fixed-text values for the shown started entry. While the
    /// lock display hides content the name falls back to
    /// タスク / サイト (through `displayTitle`) and the deadline,
    /// estimate and next start time are left empty, so nothing
    /// leaks through the format.
    private func fixedTextValues(
        at date: Date
    ) -> LiveActivityFixedTextValues {
        let item = state.selectedItem
        let next = state.allItems.indices.contains(
            state.selectedIndex + 1)
            ? state.allItems[state.selectedIndex + 1] : nil
        let showsContent = state.appLockDisplay == .show
        return LiveActivityFixedTextValues(
            taskName: dynamicIslandName(
                state.displayTitle(kind: effectiveKind),
                limit: state.nameCharacterLimit),
            count: compactCountText,
            time: LiveActivityFixedTextFormat.elapsedText(
                since: item.startedAt, at: date),
            deadline: showsContent
                ? LiveActivityFixedTextFormat.clockText(item.deadlineAt)
                : "",
            estimate: showsContent
                ? LiveActivityFixedTextFormat.estimateText(
                    item.estimateMinutes)
                : "",
            doneCount: state.formatDoneCount.map(String.init) ?? "",
            targetCount: state.formatTargetCount.map(String.init) ?? "",
            nextTaskName: next.map { nextItem in
                dynamicIslandName(
                    (state.showsTaskNames ?? true)
                        ? nextItem.title
                        : (nextItem.kind == "task" ? "タスク" : "サイト"),
                    limit: state.nameCharacterLimit)
            } ?? "",
            nextStartTime: showsContent
                ? LiveActivityFixedTextFormat.clockText(
                    next?.scheduledStartAt)
                : "",
            isOverdue: item.estimateMinutes.map { estimate in
                estimate > 0 && item.startedAt.addingTimeInterval(
                    TimeInterval(estimate * 60)) <= date
            } ?? false)
    }

    private func fixedTextView(
        template: String, plainCompact: Bool = false
    ) -> DynamicIslandFixedTextView {
        DynamicIslandFixedTextView(
            template: template,
            color: overdueColor ?? .white,
            needsTicking: template.contains("%3")
                || template.contains("%A")
                || template.contains("%B"),
            plainCompact: plainCompact,
            values: { fixedTextValues(at: $0) })
    }

    /// Compact-left fixed-text metadata for diagnostics,
    /// or nil when the item is off or hidden by the lock
    /// display. No string content is included.
    var compactLeftFixedTextDiagnostic: String? {
        guard state.leadingItems.contains(.fixedText),
              state.appLockDisplay != .hide else { return nil }
        return fixedTextView(
            template: state.effectiveFixedText,
            plainCompact: true).compactDiagnosticSummary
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
            } else {
                Text(compactCountText)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
            }
        case .time:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
            } else {
                StartedEntryLiveActivityTimer(state: state, isStale: isStale)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
            }
        case .fixedText:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
            } else if let template = state.rightFixedText,
                      !template.isEmpty {
                // Rendered even while it expands to nothing
                // (for example %A before overdue), so the
                // ticking view can show it when it appears.
                fixedTextView(template: template)
            } else {
                EmptyView()
            }
        }
    }

    @ViewBuilder
    var minimal: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color(hex: state.accentHex))
        } else if state.leadingItems.contains(.icon) {
            Image(systemName: effectiveKind == "task" ? "checklist" : state.themeSymbol)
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
        if remainingCount == 0 { return "おしまい" }
        if isNearMode {
            return "直近\(nearCount ?? 0)件／全\(remainingCount)件"
        }
        return "未完了のサイト／タスク \(remainingCount)件"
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
    /// e.g. "9:00" (time only; there is no room for a date).
    /// Empty when no shown task has a start time.
    var compactTimeText: String {
        guard let start = displayTasks.compactMap(\.scheduledStartAt)
            .min() else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "H:mm"
        return formatter.string(from: start)
    }

    /// Expanded Dynamic Island count: always near/total,
    /// whatever the count-pattern setting says, and both
    /// numbers even outside near mode.
    var expandedCountText: String {
        "\(nearCount ?? headlineCount)/\(remainingCount)件"
    }

    var compactCountText: String {
        switch effectiveCountPattern {
        case .nearAndTotal:
            return isNearMode
                ? "\(nearCount ?? 0)/\(remainingCount)件"
                : "\(remainingCount)件"
        case .plainCount:
            return "\(headlineCount)件"
        case .remainingNear:
            return "残\(headlineCount)件"
        case .remainingShort:
            return "残\(headlineCount)"
        case .numberOnly, .none, .time:
            return "\(headlineCount)"
        }
    }

    /// Fixed-text values for the first shown task. While the
    /// lock display hides content the names fall back to
    /// タスク / タスク1 / タスク2 and the deadline, estimate and
    /// next start time are left empty, so nothing leaks through
    /// the format.
    func fixedTextValues(at date: Date) -> LiveActivityFixedTextValues {
        let first = displayTasks.first
        let showsContent = appLockDisplay == .show
        return LiveActivityFixedTextValues(
            taskName: first == nil ? "" : dynamicIslandName(
                compactLeadingTitle, limit: effectiveNameCharacterLimit),
            count: compactCountText,
            time: showsContent
                ? LiveActivityFixedTextFormat.clockText(
                    first?.scheduledStartAt)
                : "",
            deadline: showsContent
                ? LiveActivityFixedTextFormat.clockText(
                    first?.deadlineAt)
                : "",
            estimate: showsContent
                ? LiveActivityFixedTextFormat.estimateText(
                    first?.estimateMinutes)
                : "",
            doneCount: formatDoneCount.map(String.init) ?? "",
            targetCount: formatTargetCount.map(String.init) ?? "",
            nextTaskName: nextTaskTitle.map { title in
                dynamicIslandName(
                    appLockDisplay == .countOnly
                        ? "タスク"
                        : ((showsTaskNames ?? true) ? title : "タスク2"),
                    limit: effectiveNameCharacterLimit)
            } ?? "",
            nextStartTime: showsContent
                ? LiveActivityFixedTextFormat.clockText(nextTaskStartAt)
                : "",
            isOverdue: first?.isOverdue(now: date) ?? false)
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

/// The next three incomplete tasks with the widget's row
/// buttons: 再生・済み always, 一時停止 and one extra action
/// by setting.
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
        if compactRows {
            // Expanded island: same size setting, capped to fit.
            switch textSize {
            case .small: return 11.5
            case .standard: return 13
            case .large: return 14.5
            }
        }
        switch textSize {
        case .small: return 13
        case .standard: return 15
        case .large: return 20
        }
    }

    private var baseCaptionFontSize: CGFloat {
        if compactRows {
            switch textSize {
            case .small: return 9.5
            case .standard: return 10.5
            case .large: return 11.5
            }
        }
        switch textSize {
        case .small: return 11
        case .standard: return 12
        case .large: return 16
        }
    }

    private var baseButtonWidth: CGFloat {
        if compactRows {
            switch buttonSize {
            case .small: return 28
            case .standard: return 32
            case .large: return 36
            }
        }
        switch buttonSize {
        case .small: return 34
        case .standard: return 40
        case .large: return 48
        }
    }

    private var baseButtonHeight: CGFloat {
        if compactRows {
            switch buttonSize {
            case .small: return 20
            case .standard: return 22
            case .large: return 24
            }
        }
        switch buttonSize {
        case .small: return 28
        case .standard: return 32
        case .large: return 38
        }
    }

    private var baseButtonIconSize: CGFloat {
        if compactRows {
            switch buttonSize {
            case .small: return 11
            case .standard: return 12
            case .large: return 13
            }
        }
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
                    SurfaceTitlePriorityRow(spacing: 6) {
                        // No 超過 badge: it took the width the
                        // name needs. An overdue row takes the
                        // chosen 超過の色 on its text instead, on
                        // the Lock Screen and in the expanded
                        // island alike. The title runs behind
                        // the right-aligned captions, time and
                        // buttons, which stay in front.
                        Text(displayTitle(task: task, index: index))
                            .font(.system(size: titleFontSize)
                                .weight(.semibold))
                            .foregroundStyle(
                                overdueTextColor(task: task)
                                    ?? skipForeground)
                            .lineLimit(1)
                            .surfaceTitleClipped()
                            .accessibilityLabel(
                                task.isOverdue()
                                    ? "\(displayTitle(task: task, index: index))、超過しています"
                                    : displayTitle(task: task, index: index))
                    } trailing: {
                        HStack(spacing: 6) {
                        captionText(tagText(task: task), task: task)
                        captionText(estimateText(task: task), task: task)
                        captionText(memoText(task: task), task: task)
                        if state.displayContent.contains(.time),
                           let startText = startTimeText(task: task) {
                            Text(startText)
                                .font(.system(size: captionFontSize)
                                    .weight(.semibold))
                                .foregroundStyle(
                                    overdueTextColor(task: task)
                                        ?? skipForeground)
                                .opacity(
                                    overdueTextColor(task: task) == nil
                                        ? 0.88 : 1)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        if (task.id.hasPrefix("task-")
                            && !task.id.hasPrefix("task-future-"))
                            || task.id.hasPrefix("site-") {
                            ForEach(
                                Array(rowSlots(task: task)
                                    .enumerated()),
                                id: \.offset) { _, slot in
                                switch slot {
                                case .startedLabel:
                                    // Sites cannot be paused,
                                    // and a hidden pause
                                    // button still says the
                                    // entry is running.
                                    Text("開始中")
                                        .font(.system(
                                            size: captionFontSize)
                                            .weight(.bold))
                                        .foregroundStyle(
                                            overdueTextColor(
                                                task: task)
                                                ?? skipForeground)
                                        .lineLimit(1)
                                        .fixedSize()
                                case .action(let action):
                                    actionButton(
                                        task: task, index: index,
                                        action: action)
                                }
                            }
                        }
                        }
                    }
                    .frame(height: baseRowHeight * scale)
                }
            }
        }
    }

    private func displayTitle(task: RemainingLiveActivityTask, index: Int) -> String {
        if state.showsTaskNames ?? true { return task.title }
        return task.id.hasPrefix("site-")
            ? "サイト\(index + 1)" : "タスク\(index + 1)"
    }

    @ViewBuilder
    private func captionText(
        _ text: String?, task: RemainingLiveActivityTask
    ) -> some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.system(size: captionFontSize).weight(.semibold))
                .foregroundStyle(
                    overdueTextColor(task: task) ?? skipForeground)
                .opacity(overdueTextColor(task: task) == nil ? 0.88 : 1)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
        }
    }

    private func tagText(task: RemainingLiveActivityTask) -> String? {
        guard state.displayContent.contains(.tag),
              !task.tag.isEmpty else { return nil }
        return task.tag
    }

    private func estimateText(task: RemainingLiveActivityTask) -> String? {
        guard state.displayContent.contains(.estimate),
              let estimate = task.estimateMinutes, estimate > 0
        else { return nil }
        return "目安\(estimate)分"
    }

    private func memoText(task: RemainingLiveActivityTask) -> String? {
        guard state.displayContent.contains(.memo),
              state.showsTaskNames ?? true,
              let memo = task.memo, !memo.isEmpty else { return nil }
        return memo
    }

    /// "9:00" (time only; there is no room for a date, and the
    /// ordering already accounts for the actual date).
    private func startTimeText(task: RemainingLiveActivityTask) -> String? {
        guard let start = task.scheduledStartAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "H:mm"
        return formatter.string(from: start)
    }

    /// The chosen 超過の色 for an overdue row's text, or nil to
    /// keep the usual colour (not overdue, or 色なし chosen).
    private func overdueTextColor(
        task: RemainingLiveActivityTask
    ) -> Color? {
        guard task.isOverdue(),
              let hex = state.overdueColor.hex else { return nil }
        return Color(hex: hex)
    }

    private func rowSlots(
        task: RemainingLiveActivityTask
    ) -> [PhoneWidgetRowSlot] {
        phoneWidgetRowButtons(
            kind: task.kind,
            canPostponeToTomorrow: task.canPostponeToTomorrow,
            started: task.startedAt != nil,
            displayOnly: false,
            showsPause: state.showsPause,
            additional: state.additionalAction).slots
    }

    /// 超過の色 for play/pause: a waiting row past its start
    /// or deadline, a started row only past its estimate,
    /// matching the widget judgement.
    private func buttonOverdueColor(
        task: RemainingLiveActivityTask
    ) -> Color? {
        let overdue: Bool
        if let startedAt = task.startedAt {
            overdue = task.estimateMinutes.map {
                $0 > 0 && startedAt.addingTimeInterval(
                    TimeInterval($0 * 60)) <= Date()
            } ?? false
        } else {
            overdue = task.isOverdue()
        }
        guard overdue, let hex = state.overdueColor.hex
        else { return nil }
        return Color(hex: hex)
    }

    private func actionButton(task: RemainingLiveActivityTask,
                              index: Int,
                              action: PhoneWidgetRowAction)
        -> some View {
        let label = "\(displayTitle(task: task, index: index))を\(action.accessibilityVerb)"
        let color = action.widgetColor(
            overdueColor: buttonOverdueColor(task: task))
        return Group {
            #if MAIN_APP
            buttonContent(action: action, label: label,
                          color: color)
            #else
            Button(intent: RemainingTaskLiveActivityIntent(
                entryID: task.id, action: action.rawValue
            )) {
                buttonContent(action: action, label: label,
                              color: color)
            }
            .buttonStyle(.plain)
            #endif
        }
    }

    private func buttonContent(action: PhoneWidgetRowAction,
                               label: String,
                               color: Color?) -> some View {
        Image(systemName: action.symbolName)
            .font(.system(size: buttonIconSize, weight: .bold))
            .frame(width: buttonWidth, height: buttonHeight)
            .background(
                // Extra action stays pale, like the widget;
                // the theme accent is not used, so red themes
                // do not read as overdue.
                color ?? Color(hex: state.inkHex).opacity(0.16),
                in: Capsule()
            )
            .overlay {
                Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1)
            }
            .contentShape(Capsule())
            .foregroundStyle(color == nil ? skipForeground : Color.white)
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
        switch PomodoroStore.loadState().effective(settings: PomodoroStore.loadSettings()).phase {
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
                // Finite row even for one button: the expanded
                // island may propose no width, and the label's
                // maxWidth infinity must not be reported back.
                LiveActivityFiniteButtonRow(spacing: 8) {
                    LiveActivityCapsuleButton(
                        title: nextAction.title, icon: nextAction.icon,
                        inkHex: state.inkHex, interactive: interactive,
                        height: fullButtonHeight,
                        fontSize: fullButtonFontSize,
                        action: .pomodoro(nextAction.action))
                }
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

    /// No rows to show (直近0件 with tasks remaining, or
    /// 全0件).
    private var isZeroState: Bool {
        state.displayTasks.isEmpty
    }

    var body: some View {
        Group {
            if isZeroState {
                zeroStateContent
            } else {
                contentStack
            }
        }
        .foregroundStyle(liveActivityForeground(backgroundHex: state.backgroundHex,
                                                photo: state.photo))
        .background { LiveActivitySeasonalDecorations(backgroundHex: state.backgroundHex) }
        .liveActivityPhotoBackground(state.photo)
    }

    /// Zero state as one row split into columns, not two
    /// rows: tomato at the left, character beside it, and
    /// the header centred in the remaining column. The
    /// row height is the tallest of what is shown: the
    /// character (as drawn), the tomato button (28, its
    /// existing label height) and the header text size.
    /// With the tomato setting off and the character size
    /// なし, neither place is kept and the row is the
    /// header text height alone. The top margin is half
    /// the card height left over after that row height,
    /// computed from the height the Lock Screen (or the
    /// 160pt preview frame) proposes, so the header cannot
    /// be squeezed into a separate row above the character.
    /// Nothing is scaled down: the character keeps its
    /// chosen size.
    private var zeroStateContent: some View {
        GeometryReader { geometry in
            let rowHeight = max(
                bottomBarHeight(standard: 42),
                lockHeaderFontSize)
            let topMargin = max(
                0, (geometry.size.height - rowHeight) / 2)
            HStack(spacing: 8) {
                if state.showsLockTomatoButton {
                    // Keep the tomato button's place (its
                    // label is 46x28) even while Pomodoro
                    // is running and no button shows, so
                    // the character beside it does not move
                    // to the left edge. A clear placeholder
                    // reserves the place explicitly; a frame
                    // on the empty button did not on device.
                    // With the setting off, no place is kept.
                    ZStack {
                        Color.clear
                        tomatoButton
                    }
                    .frame(width: 46, height: 28)
                }
                character(size: lockCharacterSize(standard: 42))
                Spacer(minLength: 0)
                headerText
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(width: geometry.size.width,
                   height: rowHeight)
            .offset(y: topMargin)
        }
    }

    /// Whether the bottom tomato/character row exists at
    /// all on the Lock Screen. The tomato setting off and
    /// the character size なし together remove the row;
    /// either one shown keeps it. The character display
    /// switch off still draws the paw fallback, so only
    /// the size なし counts as no character here.
    private var showsBottomBar: Bool {
        state.showsLockTomatoButton
            || state.lockCharacterSize != .none
    }

    private var tomatoButton: some View {
        RemainingLiveActivityPomodoroButton(
            state: state, interactive: interactive,
            compactIcon: true,
            previewShowsButton: previewShowsPomodoroButton)
    }

    private var headerText: some View {
        Text(state.headerText)
            .surfaceTitleClipped()
            .font(.system(size: lockHeaderFontSize)
                .weight(.semibold))
            .lineLimit(1)
    }

    private var contentStack: some View {
        VStack(spacing: 4) {
            if showsRows {
                RemainingLiveActivityTaskRows(
                    state: state,
                    skipForeground: liveActivityForeground(
                        backgroundHex: state.backgroundHex, photo: state.photo),
                    interactive: interactive,
                    textSize: state.lockTextSize,
                    buttonSize: state.lockButtonSize,
                    // 160pt cap minus vertical padding (12);
                    // with the tomato/character bar, also
                    // minus the spacing (4) and the bar, so
                    // every chosen row fits. With no bar, its
                    // height and the spacing go to the rows.
                    heightBudget: 148 - (showsBottomBar
                        ? 4 + bottomBarHeight(standard: 26)
                        : 0)
                )
                if showsBottomBar {
                    HStack(spacing: 8) {
                        if state.showsLockTomatoButton {
                            tomatoButton
                        }
                        Spacer(minLength: 4)
                        character(
                            size: lockCharacterSize(standard: 26))
                    }
                    .frame(height: bottomBarHeight(standard: 26))
                }
            } else {
                // Rows hidden but tasks remaining: the
                // character sits beside the header, as
                // before. The zero state is the separate
                // one-row layout above and never reaches
                // this stack.
                SurfaceTitlePriorityRow(spacing: 10) {
                    HStack(spacing: 10) {
                        character(size: lockCharacterSize(standard: 42))
                        headerText
                    }
                } trailing: {
                    // No large count here: the header already
                    // spells out the counts (直近0件／全4件,
                    // おしまい, 件数だけ表示), so a second
                    // number only duplicates it.
                    EmptyView()
                }
                .frame(height: headerHeightWithCharacter)
                if state.showsLockTomatoButton {
                    HStack(spacing: 8) {
                        tomatoButton
                            .frame(height: 28)
                        Spacer(minLength: 4)
                    }
                    .frame(height: 28)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    /// Height of the tomato/character bar, from what is
    /// shown: the tomato button's existing 28 label height
    /// when its setting is on, and the character as drawn
    /// (1.1 times its size) when its size is not なし. A
    /// large character makes the bar taller and leaves
    /// less room for the rows, which then scale down
    /// instead of dropping. With neither shown the height
    /// is zero and no bar is drawn. The rows use the small
    /// character, the zero state the large one beside the
    /// tomato button.
    private func bottomBarHeight(standard: CGFloat) -> CGFloat {
        max(state.showsLockTomatoButton ? 28 : 0,
            lockCharacterSize(standard: standard) * 1.1)
    }

    /// Height of the header row when the character sits
    /// beside the text: the character frame (1.1 times its
    /// size, as drawn) or the header text, whichever is
    /// taller, so the centered text keeps its place.
    private var headerHeightWithCharacter: CGFloat {
        max(lockCharacterSize(standard: 42) * 1.1,
            lockHeaderFontSize)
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

    /// Character and count in the camera row's left region,
    /// which is otherwise empty: the rows below keep their
    /// full height budget, so three rows plus the Pomodoro
    /// button still fit. Both are deliberately smaller than
    /// the earlier 32pt character plus subheadline count,
    /// which did not fit side by side on device (the count
    /// was dropped, and at the right it clipped). The count
    /// font also shrinks as the numbers grow, and the text
    /// is fixed horizontally so SwiftUI does not truncate it
    /// before the system region does. The count is always
    /// near/total, whatever the pattern setting says, and
    /// stays hidden while the lock display hides content.
    /// Character off or size なし leaves the count alone.
    private var expandedCountFontSize: CGFloat {
        let text = state.expandedCountText
        // Digits and the slash are about 0.6em wide; 件 is 1em.
        let units = text.reduce(CGFloat(0)) { total, character in
            total + (character == "件" ? 1 : 0.62)
        }
        return min(13, max(9, 42 / max(units, 1)))
    }

    var expandedLeading: some View {
        // Without the character the count sits at the very
        // left edge of the region and clips there, so it
        // gets a full-width space in front. With the
        // character the layout is unchanged. The count
        // alone plus the space stays narrower than the
        // character plus count, so the right side keeps
        // the room it already had.
        let showsExpandedCharacter = state.showsCharacter
            && state.lockCharacterSize != .none
        return HStack(spacing: 2) {
            if showsExpandedCharacter {
                WidgetCharacterFace(
                    characterID: state.characterID,
                    sleeping: state.remainingCount == 0,
                    size: 20,
                    accent: Color(hex: state.accentHex))
            }
            if state.appLockDisplay != .hide {
                Text(showsExpandedCharacter
                     ? state.expandedCountText
                     : "　" + state.expandedCountText)
                    .font(.system(size: expandedCountFontSize,
                                  weight: .bold)
                        .monospacedDigit())
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }
        }
    }

    var expandedCenter: some View { EmptyView() }

    @ViewBuilder
    var expandedTrailing: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
        } else {
            EmptyView()
        }
    }

    var expandedBottom: some View {
        // The expanded island is at most 160pt tall in total,
        // and the camera row plus system insets leave about
        // 109pt here. Compact rows are 24pt with 2pt spacing:
        // 3 rows = 76pt, plus 4pt spacing and a 26pt button =
        // 106pt. The rows also scale into a 72pt budget so
        // large text/button settings cannot push the Pomodoro
        // button out. The Lock Screen layout is unchanged.
        VStack(spacing: 4) {
            RemainingLiveActivityTaskRows(state: state, skipForeground: .white,
                                          interactive: interactive,
                                          textSize: state.lockTextSize,
                                          buttonSize: state.lockButtonSize,
                                          rowLimit: 3,
                                          heightBudget: 72,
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
        guard state.effectiveLeadingItems.contains(.character)
        else { return nil }
        if state.showsCharacter {
            return AnyView(WidgetCharacterFace(
                characterID: state.characterID,
                sleeping: state.remainingCount == 0,
                size: 24,
                accent: Color(hex: state.accentHex)))
        }
        guard !state.effectiveLeadingItems.contains(.icon) else { return nil }
        return AnyView(Image(systemName: "pawprint.fill")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(itemColor))
    }

    /// All left-side items off is the なし state; the widget
    /// must not wrap that empty side in a link, or the island
    /// keeps a blank region for it.
    var compactLeadingIsEmpty: Bool {
        state.effectiveLeadingItems.isEmpty
    }

    @ViewBuilder
    var compactLeading: some View {
        // Combinable left-side items, shown in icon, character,
        // task-name order. All off is the なし state.
        if state.effectiveLeadingItems.isEmpty {
            EmptyView()
        } else {
            DynamicIslandCompactLeading(
                iconSystemName: state.effectiveLeadingItems.contains(.icon)
                    ? (state.appLockDisplay == .hide
                       ? "lock.fill" : "pawprint.fill")
                    : nil,
                iconColor: state.appLockDisplay == .hide
                    ? Color(hex: state.accentHex) : itemColor,
                character: compactCharacter,
                name: state.effectiveLeadingItems.contains(.name)
                    ? dynamicIslandName(
                        state.compactLeadingTitle,
                        limit: state.effectiveNameCharacterLimit)
                    : nil,
                nameColor: overdueColor ?? .white,
                fixedTextView: state.effectiveLeadingItems.contains(.fixedText)
                    && state.appLockDisplay != .hide
                    ? AnyView(fixedTextView(
                        template: state.effectiveFixedTextForIsland,
                        plainCompact: true))
                    : nil)
            .accessibilityLabel(state.remainingCount == 0
                                ? "タスクはおしまい"
                                : "次のタスク、\(state.compactLeadingTitle)")
        }
    }

    private func fixedTextView(
        template: String, plainCompact: Bool = false
    ) -> DynamicIslandFixedTextView {
        DynamicIslandFixedTextView(
            template: template,
            color: overdueColor ?? .white,
            needsTicking: template.contains("%A")
                || template.contains("%B"),
            plainCompact: plainCompact,
            values: { state.fixedTextValues(at: $0) })
    }

    /// Compact-left fixed-text metadata for diagnostics,
    /// or nil when the item is off or hidden by the lock
    /// display. No string content is included.
    var compactLeftFixedTextDiagnostic: String? {
        guard state.effectiveLeadingItems.contains(.fixedText),
              state.appLockDisplay != .hide else { return nil }
        return fixedTextView(
            template: state.effectiveFixedTextForIsland,
            plainCompact: true).compactDiagnosticSummary
    }

    @ViewBuilder
    var compactTrailing: some View {
        switch state.effectiveRightDisplay {
        case .none:
            EmptyView()
        case .time:
            if state.compactTimeText.isEmpty {
                EmptyView()
            } else if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
            } else {
                Text(state.compactTimeText)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
            }
        case .count:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
            } else {
                Text(state.compactCountText)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
            }
        case .fixedText:
            if state.appLockDisplay == .hide {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.bold))
            } else if let template = state.effectiveRightFixedText,
                      !template.isEmpty {
                fixedTextView(template: template)
            } else {
                EmptyView()
            }
        }
    }

    @ViewBuilder
    var minimal: some View {
        if state.appLockDisplay == .hide {
            Image(systemName: "lock.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(hex: state.accentHex))
        } else if state.usesZeroDynamicIslandSettings {
            // 0件のとき個別設定: the minimal shape follows the
            // same items, so キャラクターだけ shows the
            // character and 空白 (left all off, right なし)
            // shows nothing instead of the old "0".
            if let character = compactCharacter {
                character
            } else if state.effectiveLeadingItems.contains(.icon) {
                Image(systemName: "pawprint.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(itemColor)
            } else if state.effectiveRightDisplay == .count {
                Text(state.compactCountText)
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(itemColor)
                    .lineLimit(1)
            } else if state.effectiveRightDisplay == .fixedText,
                      let template = state.effectiveRightFixedText,
                      !template.isEmpty {
                fixedTextView(template: template)
            } else if state.effectiveLeadingItems.contains(.name) {
                Text(dynamicIslandName(
                    state.compactLeadingTitle,
                    limit: state.effectiveNameCharacterLimit))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(overdueColor ?? .white)
                    .lineLimit(1)
                    .surfaceTitleClipped()
            } else if state.effectiveLeadingItems.contains(.fixedText) {
                fixedTextView(
                    template: state.effectiveFixedTextForIsland)
            } else {
                EmptyView()
            }
        } else if state.effectiveLeadingItems.contains(.icon) {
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
