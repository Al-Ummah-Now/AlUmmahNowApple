import SwiftUI

extension EnvironmentValues {
    /// How large the widget's text is wanted: 1 at the default text size.
    @Entry public var widgetTextScale: Double = 1
}

/// Hands the person's text size to the widget's text.
public struct WidgetTextScale: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var hundred: CGFloat = 100
    /// Nil follows the person's setting. A Mac has none.
    var fixed: Double?

    public init(fixed: Double? = nil) { self.fixed = fixed }

    public func body(content: Content) -> some View {
        content.environment(\.widgetTextScale, fixed ?? hundred / 100)
    }
}

/// A widget is a fixed box, so larger text leaves room for fewer lines. `content` gets how many steps of lines to leave
/// out: 0 is everything, `steps` the least. The first that fits is shown, each step in the wanted text size or halfway to
/// it; when none does, everything in the default size. No text gets smaller than it is at the default size.
public struct WidgetFit<Content: View>: View {
    @Environment(\.widgetTextScale) private var scale
    let steps: Int
    /// At the default text size too, for the smallest iPhones. Where the large number or a chart gives way instead, not.
    var always = false
    let content: (Int) -> Content

    public init(steps: Int, always: Bool = false, @ViewBuilder content: @escaping (Int) -> Content) {
        self.steps = steps
        self.always = always
        self.content = content
    }

    public var body: some View {
        if scale <= 1, !always {
            content(0)
        } else {
            ViewThatFits(in: .vertical) {
                ForEach(Array(tries.enumerated()), id: \.offset) {
                    WidgetTry(step: $0.element.step, scale: $0.element.scale, content: content)
                }
            }
        }
    }

    private struct Try {
        var step: Int
        var scale: Double
    }

    private var tries: [Try] {
        let everything = Try(step: 0, scale: min(1, scale))
        var tries: [Try] = []
        if scale > 1 {
            tries = (0...steps).flatMap { [Try(step: $0, scale: scale), Try(step: $0, scale: (1 + scale) / 2)] }
            // Slightly larger text is not worth a line.
            if scale < 1.2 { tries.insert(everything, at: 2) }
        }
        if always { tries += (0...steps).map { Try(step: $0, scale: everything.scale) } }
        tries.append(everything)
        return tries
    }
}

/// One of the tries as a view of its own: built inside `ViewThatFits`, all of them together outgrow the stack.
private struct WidgetTry<Content: View>: View {
    let step: Int
    let scale: Double
    let content: (Int) -> Content

    var body: some View { content(step).environment(\.widgetTextScale, scale) }
}
