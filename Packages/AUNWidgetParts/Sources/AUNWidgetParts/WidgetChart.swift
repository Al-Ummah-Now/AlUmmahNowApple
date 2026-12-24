import AUNDesign
import SwiftUI

/// A period's days: a gold area with a soft glow, or bars. In Arabic time runs from the right.
public struct WidgetChart: View {
    public enum Style: Sendable { case area, bars }

    @Environment(\.widgetTheme) private var shared
    @Environment(\.layoutDirection) private var direction
    let values: [Double]
    /// The period before, drawn as a quiet line on the same scale.
    var previous: [Double]?
    var style: Style = .area
    /// The last day has only begun, so it is drawn apart: dashed to a point, or an outlined bar.
    var lastIsOpen = true
    /// A dotted line at the highest day, for the label above it.
    var showsTop = false

    public init(
        values: [Double], previous: [Double]? = nil, style: Style = .area, lastIsOpen: Bool = true, showsTop: Bool = false
    ) {
        self.values = values
        self.previous = previous
        self.style = style
        self.lastIsOpen = lastIsOpen
        self.showsTop = showsTop
    }

    /// More bars than this would run into one another in a small widget.
    public static let mostBars = 31

    public var body: some View {
        Canvas { context, size in
            let plot = WidgetPlot(
                values: values, top: max(values.max() ?? 0, previous?.max() ?? 0), size: size, rtl: direction == .rightToLeft)
            let gold = WidgetGold(shared.theme)
            rule(at: plot.floor, gold.rule, dash: [], in: &context, size)
            if showsTop, let highest = values.max(), highest > 0 {
                rule(at: plot.y(highest), gold.ghost.opacity(0.6), dash: [1.5, 3], in: &context, size)
            }
            if style == .bars, values.count <= Self.mostBars {
                bars(plot, gold, in: &context)
            } else {
                area(plot, gold, in: &context)
            }
        }
        .accessibilityHidden(true)
    }

    private func rule(at y: CGFloat, _ color: Color, dash: [CGFloat], in context: inout GraphicsContext, _ size: CGSize) {
        let line = Path {
            $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dash))
    }

    private func area(_ plot: WidgetPlot, _ gold: WidgetGold, in context: inout GraphicsContext) {
        if let previous, previous.count == values.count {
            let ghost = WidgetCurve.path(plot.points(previous))
            context.stroke(ghost, with: .color(gold.ghost.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        let points = plot.points(values)
        guard let end = points.last, points.count > 1 else { return }
        let closed = lastIsOpen ? Array(points.dropLast()) : points
        guard let from = closed.first, let to = closed.last else { return }
        let line = WidgetCurve.path(closed)
        var fill = line
        fill.addLine(to: CGPoint(x: to.x, y: plot.floor))
        fill.addLine(to: CGPoint(x: from.x, y: plot.floor))
        fill.closeSubpath()
        context.fill(
            fill,
            with: .linearGradient(
                Gradient(colors: [gold.line.opacity(0.5), gold.line.opacity(0.04)]), startPoint: CGPoint(x: 0, y: plot.inset),
                endPoint: CGPoint(x: 0, y: plot.floor)))
        let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        context.drawLayer { glow in
            glow.addFilter(.blur(radius: 3))
            glow.stroke(line, with: .color(gold.deep.opacity(0.7)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        context.stroke(line, with: .color(gold.line), style: stroke)
        if lastIsOpen {
            let open = Path {
                $0.move(to: to); $0.addLine(to: end)
            }
            context.stroke(open, with: .color(gold.line), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 3.5]))
        }
        context.fill(
            Path(ellipseIn: CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10)), with: .color(gold.line.opacity(0.3)))
        context.fill(Path(ellipseIn: CGRect(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5)), with: .color(gold.line))
    }

    private func bars(_ plot: WidgetPlot, _ gold: WidgetGold, in context: inout GraphicsContext) {
        for index in values.indices {
            let bar = plot.bar(index)
            let shape = UnevenRoundedRectangle(topLeadingRadius: bar.width / 2, topTrailingRadius: bar.width / 2)
            if lastIsOpen, index == values.count - 1 {
                let outline = shape.path(in: bar.insetBy(dx: 0.6, dy: 0.6))
                context.fill(outline, with: .color(gold.line.opacity(0.2)))
                context.stroke(outline, with: .color(gold.line), lineWidth: 1.2)
            } else {
                context.fill(
                    shape.path(in: bar),
                    with: .linearGradient(
                        Gradient(colors: [gold.line, gold.deep.opacity(0.75)]), startPoint: CGPoint(x: 0, y: plot.inset),
                        endPoint: CGPoint(x: 0, y: plot.floor)))
            }
        }
    }
}

/// Where each day of a chart lies.
struct WidgetPlot {
    let values: [Double]
    let top: Double
    let size: CGSize
    let rtl: Bool
    /// Room for the glow and the last point.
    let inset: CGFloat = 5

    var floor: CGFloat { size.height - 0.5 }

    func y(_ value: Double) -> CGFloat {
        guard top > 0 else { return floor }
        return floor - (floor - inset) * CGFloat(min(1, max(0, value / top)))
    }

    /// `index` days from the period's first, on the side where time starts.
    private func x(_ along: CGFloat) -> CGFloat { rtl ? size.width - along : along }

    func points(_ values: [Double]) -> [CGPoint] {
        let step = (size.width - inset) / CGFloat(max(1, values.count - 1))
        return values.enumerated().map { CGPoint(x: x(CGFloat($0.offset) * step), y: y($0.element)) }
    }

    func bar(_ index: Int) -> CGRect {
        let pitch = size.width / CGFloat(max(1, values.count))
        let width = min(14, max(1, pitch * 0.62))
        let center = x((CGFloat(index) + 0.5) * pitch)
        // A day with views never looks like a day without any.
        let height = max(values[index] > 0 ? 2 : 0, floor - y(values[index]))
        return CGRect(x: center - width / 2, y: floor - height, width: width, height: height)
    }
}

/// A smooth line through every point that never rises above or falls below its neighbours (Fritsch–Carlson), so the curve
/// shows no value that was not counted.
enum WidgetCurve {
    static func path(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            guard points.count > 1 else { return }
            let slopes = zip(points, points.dropFirst()).map { ($1.y - $0.y) / ($1.x - $0.x) }
            var tangents = [slopes[0]]
            for (before, after) in zip(slopes, slopes.dropFirst()) {
                tangents.append(before * after <= 0 ? 0 : 2 * before * after / (before + after))
            }
            tangents.append(slopes[slopes.count - 1])
            for index in 1..<points.count {
                let (from, to) = (points[index - 1], points[index])
                let third = (to.x - from.x) / 3
                path.addCurve(
                    to: to, control1: CGPoint(x: from.x + third, y: from.y + tangents[index - 1] * third),
                    control2: CGPoint(x: to.x - third, y: to.y - tangents[index] * third))
            }
        }
    }
}
