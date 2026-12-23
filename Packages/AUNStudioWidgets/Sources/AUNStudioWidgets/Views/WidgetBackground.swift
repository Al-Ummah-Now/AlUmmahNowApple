import AUNDesign
import SwiftUI
import WidgetKit

/// The widget's ground: the theme's surface with a warm light at the top, a thin line of gold along the edge and a star
/// pattern fading out of the far corner.
struct WidgetGround: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.layoutDirection) private var direction
    @Environment(\.widgetTextScale) private var scale
    let kind: StudioWidgetKind
    let size: WidgetSize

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
            StarPattern(
                color: StarPattern.gold(shared.theme), place: .corner(rtl: direction == .rightToLeft),
                quiet: PatternQuiet(kind: kind, size: size, scale: scale))
            ContainerRelativeShape().strokeBorder(
                LinearGradient(
                    colors: [Color(colors.primary).opacity(0.65), Color(colors.primary).opacity(0.08)], startPoint: .top,
                    endPoint: .bottom),
                lineWidth: 1)
        }
    }
}

/// Where a widget's text lies on the pattern, which is quieter there. WidgetKit draws the ground apart from the text, so
/// the ground knows the places by the widget's layout.
struct PatternQuiet: Equatable {
    /// An ellipse, `x` measured from the trailing edge.
    struct Area: Equatable {
        var x: CGFloat
        var y: CGFloat
        var width: CGFloat
        var height: CGFloat
    }

    /// How much of the pattern is left behind text.
    static let left = 0.4

    /// Of the whole pattern: a widget with rows of text up to the far edge has no empty corner.
    var strength = 1.0
    var areas: [Area] = []
    /// The lines at the bottom, with the time of the numbers.
    var foot: CGFloat = 0

    static let none = PatternQuiet()

    private init() {}

    init(kind: StudioWidgetKind, size: WidgetSize, scale: Double) {
        let grown = max(1, scale)
        foot = 16 + 18 * grown
        switch (kind, size) {
        case (.overview, .small): foot = 16 + 56 * grown
        case (.live, .small): foot = 16 + 36 * grown
        case (.views, .small), (.subscribers, .small), (.watchTime, .small):
            // The change stands under the number, on the near side.
            areas = [Area(x: 120, y: 84, width: 130 * grown, height: 40 * grown)]
        case (.views, _), (.subscribers, _), (.watchTime, _):
            // The channel's name with the change and its note under it.
            let bottom = (size == .large ? 88 : 78) * grown
            areas = [Area(x: 62 * grown, y: 8 + bottom / 2, width: 210 * grown, height: bottom + 32)]
        case (.latest, .large): areas = [Area(x: 62 * grown, y: 24 * grown, width: 200 * grown, height: 50 * grown)]
        case (.overview, .large): break
        default: strength = 0.6
        }
    }
}

/// Eight-pointed stars in interlaced bands (`StarLattice`): only the two edges of each band are drawn, and they open into
/// each other where bands cross. Not drawn where the system recolours the widget or the person asked for a plainer screen.
struct StarPattern: View {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    let color: Color
    let place: StarLattice.Place
    var quiet = PatternQuiet.none

    var body: some View {
        if Self.isShown(mode: mode, contrast: contrast, reducesTransparency: reducesTransparency) {
            Canvas { context, size in draw(StarLattice.of(size, place), in: &context, size) }
                .accessibilityHidden(true)
        }
    }

    /// Tinted, clear and vibrant widgets have one colour for text and pattern alike.
    nonisolated static func isShown(mode: WidgetRenderingMode, contrast: ColorSchemeContrast, reducesTransparency: Bool) -> Bool {
        mode == .fullColor && contrast == .standard && !reducesTransparency
    }

    /// The theme's gold that shows on its ground.
    static func gold(_ theme: FanousTheme) -> Color { Color(theme.isDark ? theme.colors.primary : theme.colors.motif) }

    private func draw(_ lattice: StarLattice, in context: inout GraphicsContext, _ size: CGSize) {
        context.opacity = quiet.strength
        context.drawLayer { layer in
            layer.fill(lattice.stars, with: shading(lattice, 0.1, size))
            layer.drawLayer { bands in
                bands.stroke(lattice.lines, with: shading(lattice, 0.6, size), style: Self.line(lattice.band.outer))
                bands.blendMode = .destinationOut
                bands.stroke(lattice.lines, with: .color(.black), style: Self.line(lattice.band.inner))
            }
            layer.blendMode = .destinationOut
            soften(&layer, size)
        }
    }

    private static func line(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    private func shading(_ lattice: StarLattice, _ opacity: Double, _ size: CGSize) -> GraphicsContext.Shading {
        guard case .corner(let rtl) = place else { return .color(color.opacity(opacity)) }
        return .radialGradient(
            Gradient(stops: [
                .init(color: color.opacity(opacity), location: 0), .init(color: color.opacity(opacity * 0.7), location: 0.45),
                .init(color: color.opacity(0), location: 1),
            ]), center: CGPoint(x: rtl ? 0 : size.width, y: 0), startRadius: 0, endRadius: lattice.reach)
    }

    /// Takes the pattern back behind text, with soft edges.
    private func soften(_ layer: inout GraphicsContext, _ size: CGSize) {
        let taken = Color.black.opacity(1 - PatternQuiet.left)
        if quiet.foot > 0 {
            layer.fill(
                Path(CGRect(x: 0, y: size.height - quiet.foot - 16, width: size.width, height: quiet.foot + 16)),
                with: .linearGradient(
                    Gradient(colors: [.black.opacity(0), taken]), startPoint: CGPoint(x: 0, y: size.height - quiet.foot - 16),
                    endPoint: CGPoint(x: 0, y: size.height - quiet.foot), options: []))
        }
        for area in quiet.areas {
            var ellipse = layer
            ellipse.translateBy(x: place == .corner(rtl: true) ? area.x : size.width - area.x, y: area.y)
            ellipse.scaleBy(x: area.width / 2, y: area.height / 2)
            ellipse.fill(
                Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: taken, location: 0), .init(color: taken, location: 0.6),
                        .init(color: .black.opacity(0), location: 1),
                    ]), center: .zero, startRadius: 0, endRadius: 1))
        }
    }
}
