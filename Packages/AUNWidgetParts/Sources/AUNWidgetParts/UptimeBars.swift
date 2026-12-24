import AUNDesign
import SwiftUI

/// A bar for each day: gold when all of it worked, red when not, faint when nobody measured. Where the bars would run
/// into each other one stands for several days and shows the worst of them.
public struct UptimeBars: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.layoutDirection) private var direction
    let days: [Double?]
    /// Nil takes the room there is.
    var height: CGFloat?

    public init(days: [Double?], height: CGFloat? = 26) {
        self.days = days
        self.height = height
    }

    public var body: some View {
        Canvas { context, size in
            let colors = shared.theme.colors
            let bars = Self.bars(days, most: Int(size.width / 3.5))
            let pitch = size.width / CGFloat(max(1, bars.count))
            let gold = WidgetGold(shared.theme).deep.opacity(0.75)
            for (index, day) in bars.enumerated() {
                let place = CGFloat(direction == .rightToLeft ? bars.count - 1 - index : index)
                let bar = CGRect(x: place * pitch, y: 0, width: max(1, pitch - 1.5), height: size.height)
                let color: Color =
                    switch day {
                    case nil: Color(colors.divider)
                    case .some(let share) where share < 0.999: Color(colors.errorText)
                    default: gold
                    }
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(color))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// At most so many bars, each the lowest measured share of the same number of days, counted back from today.
    nonisolated static func bars(_ days: [Double?], most: Int) -> [Double?] {
        guard most > 0, days.count > most else { return days }
        let size = (days.count + most - 1) / most
        return stride(from: days.count, to: 0, by: -size).reversed().map { end in
            days[max(0, end - size)..<end].compactMap(\.self).min()
        }
    }
}
