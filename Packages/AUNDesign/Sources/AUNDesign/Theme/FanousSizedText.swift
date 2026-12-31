import SwiftUI

/// Text at a size between the token roles, in the theme's typeface, for a design that names its sizes (the Shorts cards).
/// It takes the room of `lines` lines whether it fills them or not, the same in English and Arabic, and grows with
/// Dynamic Type.
private struct FanousSizedText: ViewModifier {
    @Environment(\.fanous) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let lines: Int

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle, lines: Int) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.lines = lines
    }

    func body(content: Content) -> some View {
        let arabic = locale.language.languageCode == .arabic
        let family = FanousTypeface.family(arabic ? theme.tokens.font.arabic : theme.tokens.font.latin)
        let box = Self.lineBox(theme, size: size)
        let styled = content.font(theme.font(size: size, weight: weight, arabic: arabic)).lineLimit(lines)
        Group {
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) {
                let drop = FanousTypeface.centringDrop(
                    family: family, arabic: arabic, size: size, box: box, displayScale: displayScale)
                styled.lineHeight(.exact(points: box)).baselineOffset(-drop)
            } else {
                styled
            }
        }
        .multilineTextAlignment(.leading)
        .frame(height: box * CGFloat(lines), alignment: .topLeading)
    }

    /// The taller of the theme's Latin and Arabic lines at `size`.
    static func lineBox(_ theme: FanousTheme, size: CGFloat) -> CGFloat {
        let style = FanousTypeStyle(size: size, weight: 400, lineHeight: 1.35, letterSpacing: 0)
        return [theme.tokens.font.latin, theme.tokens.font.arabic]
            .map { FanousTypeface.drawnLine(family: FanousTypeface.family($0), style: style) }
            .reduce(0, max).rounded(.up)
    }
}

extension View {
    /// Text at exactly `size` points (at the default text size) in the room of `lines` lines.
    public func fanousSizedText(
        _ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle, lines: Int = 1
    ) -> some View {
        modifier(FanousSizedText(size: size, weight: weight, relativeTo: style, lines: lines))
    }
}
