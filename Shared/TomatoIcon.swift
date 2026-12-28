import SwiftUI

/// Titles on widgets, Live Activity, Dynamic Island, the
/// Watch app and their settings previews never show an
/// ellipsis: a title that does not fit is simply clipped
/// where it runs out, so the characters that do fit keep
/// their full width beside the icons. App list/card titles,
/// novel titles and URLs keep their usual truncation.
///
/// The custom layout is the important part. A plain
/// `fixedSize` text reports its full ideal width to the
/// enclosing stack, so a long title can push the time and
/// buttons off the surface and lose its own left edge.
/// This layout instead accepts the width it is offered,
/// keeps the title's left edge at the offered origin, and
/// lets the container clip the overflow on the right.
private struct SurfaceTitleClippedLayout: Layout {
    var lineLimit: Int

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let title = subviews.first else { return .zero }
        let ideal = title.sizeThatFits(.unspecified)
        let offeredWidth = proposal.width ?? ideal.width
        let width = min(max(offeredWidth, 0), ideal.width)
        guard lineLimit > 1 else {
            return CGSize(width: width, height: ideal.height)
        }
        let wrapped = title.sizeThatFits(
            ProposedViewSize(width: width, height: nil))
        return CGSize(
            width: width,
            height: min(wrapped.height, ideal.height * CGFloat(lineLimit)))
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let title = subviews.first else { return }
        if lineLimit > 1 {
            title.place(
                at: bounds.origin,
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        } else {
            // Offer no width limit so the text keeps its full
            // character widths; the container clips it at the
            // right edge instead of truncating with an ellipsis.
            title.place(at: bounds.origin, proposal: .unspecified)
        }
    }
}

private struct SurfaceTitleClippedModifier: ViewModifier {
    @Environment(\.lineLimit) private var environmentLineLimit

    func body(content: Content) -> some View {
        SurfaceTitleClippedLayout(
            lineLimit: max(environmentLineLimit ?? 1, 1)
        ) {
            content.lineLimit(nil)
        }
        .clipped()
        // The time, count and buttons beside a title keep
        // their width first; the title takes what remains.
        .layoutPriority(-1)
    }
}

extension PhoneWidgetRowAction {
    /// Widget action colour matching the app list: play is
    /// teal, pause is orange, and the done paw is green.
    /// Only play/pause take the widget's 超過の色 while
    /// overdue; nil from the caller (not overdue, or 色なし)
    /// keeps the usual colour. Additional actions return
    /// nil so each surface can keep its pale treatment.
    func widgetColor(overdueColor: Color?) -> Color? {
        switch self {
        case .start: return overdueColor ?? .teal
        case .pause: return overdueColor ?? .orange
        case .done: return .green
        case .skip, .tomorrow: return nil
        }
    }
}

extension View {
    func surfaceTitleClipped() -> some View {
        modifier(SurfaceTitleClippedModifier())
    }
}

/// Layout for `SurfaceTitlePriorityRow`. Measuring the
/// trailing side and clipping the title happen in the same
/// layout pass, so static surfaces (widgets and Live
/// Activity) do not depend on a preference/state update
/// arriving before the snapshot is taken.
private struct SurfaceTitlePriorityLayout: Layout {
    var spacing: CGFloat
    var alignment: VerticalAlignment

    /// A finite, non-negative cap from a proposal, or nil
    /// when the surface proposed nothing usable.
    private func cap(_ value: CGFloat?) -> CGFloat? {
        value.flatMap { $0.isFinite ? max(0, $0) : nil }
    }

    /// Measure the trailing side inside the proposed
    /// bounds. A trailing side with no finite ideal size
    /// (a ticking time text) is measured again inside the
    /// proposal instead of being dropped to width zero
    /// and vanishing, and a height far beyond the row
    /// (the same texts can report an enormous finite
    /// height) is capped to the proposal, or to the
    /// title side's height when the surface proposed no
    /// height, so it cannot push the buttons below the
    /// row out of the surface cap. Legitimate trailing
    /// content (counts, captions, buttons) keeps its
    /// measured size within the proposal, as before.
    /// No new size values: every bound comes from the
    /// proposal or from the title side itself.
    private func trailingSize(
        _ trailing: LayoutSubviews.Element,
        proposal: ProposedViewSize,
        titleHeight: CGFloat?
    ) -> CGSize {
        let widthCap = cap(proposal.width)
        let heightCap = cap(proposal.height) ?? titleHeight
        var ideal = trailing.sizeThatFits(.unspecified)
        let pathological = !ideal.width.isFinite
            || !ideal.height.isFinite
        if pathological
            || (widthCap.map { ideal.width > $0 } ?? false)
            || (heightCap.map { ideal.height > $0 } ?? false) {
            ideal = trailing.sizeThatFits(
                ProposedViewSize(
                    width: widthCap, height: heightCap))
        }
        let width: CGFloat
        if ideal.width.isFinite {
            width = min(max(0, ideal.width), widthCap ?? .infinity)
        } else {
            // Still no finite width inside the proposal:
            // give it the proposed width rather than zero,
            // so the content is placed instead of dropped.
            width = widthCap ?? 0
        }
        let height: CGFloat
        if ideal.height.isFinite {
            // Only the pathological case is capped to the
            // title height; a legitimate trailing side
            // taller than the title (row buttons beside a
            // one-line title) keeps its height when the
            // surface proposed none.
            let capHeight = cap(proposal.height)
                ?? (pathological ? titleHeight : nil)
            height = min(max(0, ideal.height),
                         capHeight ?? .infinity)
        } else {
            height = heightCap ?? 0
        }
        return CGSize(width: width, height: height)
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let title = subviews[0]
        let trailing = subviews[1]
        let titleIdeal = title.sizeThatFits(.unspecified)
        // A title containing a max-width frame reports an
        // infinite ideal width. Returning that (when the
        // surface proposes no width, as the Dynamic Island
        // expanded bottom region does) invalidates the
        // whole island layout and it renders as an empty
        // black bar, while the Lock Screen, which proposes
        // a finite width, looked fine. Never return a
        // non-finite size.
        let finiteTitleWidth = titleIdeal.width.isFinite
            ? titleIdeal.width : 0
        let finiteTitleHeight = titleIdeal.height.isFinite
            ? titleIdeal.height : 0
        let trailingSize = trailingSize(
            trailing, proposal: proposal,
            titleHeight: finiteTitleHeight)
        let gap = trailingSize.width > 0 ? spacing : 0
        let proposedWidth = cap(proposal.width)
        let width = proposedWidth
            ?? (finiteTitleWidth + gap + trailingSize.width)
        // The trailing captions are truncatable text. Cap
        // their measured width to the surface so a long tag,
        // estimate and memo cannot push the whole row (and
        // its buttons) outside the Dynamic Island bounds;
        // the buttons keep priority inside that width.
        let trailingWidth = min(trailingSize.width, width)
        let titleWidth = max(0, width - gap - trailingWidth)
        // Measure the title at its ideal height. Offering
        // the row's proposed height let a title whose only
        // content is a fixed-size icon (the small Pomodoro
        // widget at idle, where the phase label is hidden)
        // collapse to no height inside its max-width frame,
        // so the tomato vanished and the time moved up.
        let titleSize = title.sizeThatFits(
            ProposedViewSize(width: titleWidth, height: nil))
        let titleHeight = titleSize.height.isFinite
            ? titleSize.height : finiteTitleHeight
        let rowHeight = max(titleHeight, trailingSize.height)
        return CGSize(
            width: width,
            height: cap(proposal.height).map {
                min(rowHeight, $0)
            } ?? rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count == 2 else { return }
        let title = subviews[0]
        let trailing = subviews[1]
        let titleIdeal = title.sizeThatFits(.unspecified)
        // Place the trailing side inside the row bounds:
        // width and height both capped to the bounds, so
        // a ticking time text cannot be placed at width
        // zero or with a height that leaves the row.
        let measured = trailingSize(
            trailing,
            proposal: ProposedViewSize(
                width: max(0, bounds.width),
                height: max(0, bounds.height)),
            titleHeight: titleIdeal.height.isFinite
                ? titleIdeal.height : nil)
        let trailingWidth = min(
            measured.width, max(0, bounds.width))
        let trailingHeight = min(
            measured.height, max(0, bounds.height))
        let gap = trailingWidth > 0 ? spacing : 0
        // The title is offered the full surface width minus
        // the priority trailing side. Visually this is the
        // title running behind the time/count/buttons with
        // the overlapped part hidden: no background band is
        // drawn, so photo and seasonal backgrounds stay
        // continuous, and the title's left edge never moves.
        let titleWidth = max(
            0, bounds.width - gap - trailingWidth)
        let titleSize = title.sizeThatFits(
            ProposedViewSize(width: titleWidth, height: nil))
        let titleHeight = min(
            titleSize.height.isFinite ? titleSize.height : 0,
            max(0, bounds.height))
        func yOffset(for height: CGFloat) -> CGFloat {
            alignment == .top
                ? bounds.minY
                : bounds.minY + (bounds.height - height) / 2
        }
        title.place(
            at: CGPoint(x: bounds.minX, y: yOffset(for: titleHeight)),
            proposal: ProposedViewSize(
                width: titleWidth, height: titleHeight))
        trailing.place(
            at: CGPoint(
                x: bounds.maxX - trailingWidth,
                y: yOffset(for: trailingHeight)),
            proposal: ProposedViewSize(
                width: trailingWidth,
                height: trailingHeight))
    }
}

/// A row whose title runs to the trailing edge of the
/// surface, behind the right-aligned time, count or
/// buttons. The trailing side has priority and the part
/// of the title underneath it is hidden rather than
/// covered with a background band, so photo and seasonal
/// backgrounds stay continuous. The title's left edge is
/// never moved.
struct SurfaceTitlePriorityRow<Title: View, Trailing: View>: View {
    var spacing: CGFloat
    var alignment: VerticalAlignment = .center
    @ViewBuilder var title: () -> Title
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        SurfaceTitlePriorityLayout(
            spacing: spacing, alignment: alignment
        ) {
            // No max-width frame: the layout places the
            // title with an explicit width, and a max-width
            // frame makes its ideal width infinite (see
            // the layout's finite guard).
            title()
                .fixedSize(horizontal: false, vertical: true)
            trailing()
        }
    }
}

/// Red tomato mark for Pomodoro. SF Symbols has no tomato, so it is
/// drawn from shapes: a red body with a green calyx on top. Shared by
/// the app, widgets, Live Activity and Watch so every surface shows
/// the same mark.
struct TomatoIcon: View {
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            // Body, slightly wider than tall like a real tomato.
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.96, green: 0.36, blue: 0.30),
                                 Color(red: 0.85, green: 0.16, blue: 0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size * 0.96, height: size * 0.86)
                .offset(y: size * 0.07)
            // Highlight.
            Ellipse()
                .fill(Color.white.opacity(0.35))
                .frame(width: size * 0.30, height: size * 0.18)
                .rotationEffect(.degrees(-24))
                .offset(x: -size * 0.22, y: -size * 0.08)
            // Calyx: three green leaves fanning out from the top.
            ForEach([-32.0, 0.0, 32.0], id: \.self) { angle in
                Ellipse()
                    .fill(Color(red: 0.22, green: 0.62, blue: 0.30))
                    .frame(width: size * 0.20, height: size * 0.42)
                    .offset(y: -size * 0.16)
                    .rotationEffect(.degrees(angle))
                    .offset(y: -size * 0.28)
            }
            // Stem.
            Capsule()
                .fill(Color(red: 0.16, green: 0.48, blue: 0.24))
                .frame(width: size * 0.10, height: size * 0.26)
                .rotationEffect(.degrees(14))
                .offset(x: size * 0.03, y: -size * 0.46)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Tomato mark plus a text label, for places where the word fits.
struct PomodoroTomatoLabel: View {
    var text: String
    var iconSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 5) {
            TomatoIcon(size: iconSize)
            Text(text)
                .lineLimit(1)
        }
    }
}
