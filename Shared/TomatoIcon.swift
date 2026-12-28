import SwiftUI

/// Titles on widgets, Live Activity, Dynamic Island, the
/// Watch app and their settings previews never show an
/// ellipsis: a title that does not fit is simply clipped
/// where it runs out, so the characters that do fit keep
/// their full width beside the icons. App list/card titles,
/// novel titles and URLs keep their usual truncation.
extension View {
    func surfaceTitleClipped() -> some View {
        ViewThatFits(in: .horizontal) {
            lineLimit(1)
            lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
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
