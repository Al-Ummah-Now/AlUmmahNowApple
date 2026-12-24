import AUNWidgetParts
import SwiftUI

extension WidgetGround {
    init(kind: StudioWidgetKind, size: WidgetSize) {
        self.init { scale in PatternQuiet(kind: kind, size: size, scale: scale) }
    }
}

extension PatternQuiet {
    /// By the widget's layout.
    init(kind: StudioWidgetKind, size: WidgetSize, scale: Double) {
        self.init()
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
