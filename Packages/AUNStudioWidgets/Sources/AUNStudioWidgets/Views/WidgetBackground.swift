import AUNDesign
import SwiftUI

/// The widget's ground: the theme's surface with a warm light at the top, a thin line of gold along the edge and a star
/// pattern fading out of the far corner.
struct WidgetGround: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let colors = shared.theme.colors
        ZStack {
            LinearGradient(
                colors: shared.theme.isDark
                    ? [Color(colors.surfaceRaised), Color(colors.background)]
                    : [Color(colors.surfaceRaised), Color(colors.surface)],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(
                colors: [Color(colors.primary).opacity(shared.theme.isDark ? 0.18 : 0.24), Color(colors.primary).opacity(0)],
                center: .topLeading, startRadius: 0, endRadius: 220)
            StarPattern(color: Color(colors.primary), rtl: direction == .rightToLeft)
                .opacity(shared.theme.isDark ? 0.24 : 0.42)
            ContainerRelativeShape().strokeBorder(
                LinearGradient(
                    colors: [Color(colors.primary).opacity(0.65), Color(colors.primary).opacity(0.08)], startPoint: .top,
                    endPoint: .bottom),
                lineWidth: 1)
        }
    }
}

/// Eight-pointed stars, each two squares, that touch at their points. They fade away from the top trailing corner.
struct StarPattern: View {
    let color: Color
    let rtl: Bool
    private static let tile: CGFloat = 34
    private static let reach: CGFloat = 170

    var body: some View {
        Canvas { context, size in
            let corner = CGPoint(x: rtl ? 0 : size.width, y: 0)
            var path = Path()
            let columns = Int(Self.reach / Self.tile) + 1
            for column in 0..<columns {
                for row in 0..<columns {
                    let away = (CGFloat(column) + 0.35) * Self.tile
                    let center = CGPoint(x: rtl ? away : size.width - away, y: (CGFloat(row) + 0.35) * Self.tile)
                    path.addPath(Self.star(center: center, radius: Self.tile / 2))
                }
            }
            context.stroke(
                path,
                with: .radialGradient(
                    Gradient(colors: [color, color.opacity(0)]), center: corner, startRadius: 0, endRadius: Self.reach),
                lineWidth: 0.7)
        }
        .accessibilityHidden(true)
    }

    static func star(center: CGPoint, radius: CGFloat) -> Path {
        Path { path in
            for turn in [0, CGFloat.pi / 4] {
                let corners = (0..<4).map { index -> CGPoint in
                    let angle = turn + CGFloat(index) * .pi / 2
                    return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                }
                path.addLines(corners)
                path.closeSubpath()
            }
        }
    }
}
