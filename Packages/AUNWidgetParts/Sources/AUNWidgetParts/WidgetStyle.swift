import AUNCoreBridge
import AUNDesign
import SwiftUI
import WidgetKit

/// The shapes a widget comes in. WidgetKit's extra large iPad family is not offered.
public enum WidgetSize: String, CaseIterable, Sendable {
    case small, medium, large, circular, rectangular, inline

    public init(_ family: WidgetFamily) {
        switch family {
        case .systemMedium: self = .medium
        case .systemLarge, .systemExtraLarge: self = .large
        #if os(iOS)
            case .accessoryCircular: self = .circular
            case .accessoryRectangular: self = .rectangular
            case .accessoryInline: self = .inline
        #endif
        default: self = .small
        }
    }

    /// On the Lock Screen, where the system draws in one colour.
    public var isAccessory: Bool { [.circular, .rectangular, .inline].contains(self) }
}

/// The site theme by reference. It is 12 KB, and a view that reads it from the environment keeps a copy: with one in every
/// text a widget outgrew the 1 MB stack of an iPhone's main thread (simulators have 8 MB).
public final class WidgetTheme: Sendable {
    public let theme: FanousTheme

    public init(_ theme: FanousTheme) { self.theme = theme }
}

extension EnvironmentValues {
    @Entry public var widgetTheme = WidgetTheme(FanousTheme(.fallback, dark: false))
}

/// The text sizes of a widget at the default text size. A widget is a fixed box, so they are smaller than the app's
/// roles; they grow with the person's text size, the large ones less than the small ones (`WidgetFit` makes the room).
public enum WidgetTextRole: CaseIterable, Sendable {
    case figure, largeFigure, value, title, body, note

    public var size: Double {
        switch self {
        case .largeFigure: 42
        case .figure: 34
        case .value: 18
        case .title: 14
        case .body: 13
        case .note: 11
        }
    }

    var weight: Font.Weight {
        switch self {
        case .figure, .largeFigure: .bold
        case .value, .title: .semibold
        case .body, .note: .regular
        }
    }

    /// The size at a text scale (`widgetTextScale`).
    public func size(_ scale: Double) -> Double {
        guard scale > 1 else { return size * scale }
        let growth =
            switch self {
            case .figure, .largeFigure: 0.3
            case .value, .title: 0.6
            case .body: 0.8
            case .note: 1.0
            }
        return size * (1 + (scale - 1) * growth)
    }

    /// How far text may shrink to fit its line: `smallest` of its size, but never below the default text size's.
    func shrink(_ smallest: Double, _ scale: Double) -> Double {
        scale > 1 ? min(1, max(smallest, size / size(scale))) : smallest
    }
}

private struct WidgetTextStyle: ViewModifier {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.l10n.language) private var language
    @Environment(\.widgetTextScale) private var scale
    let role: WidgetTextRole
    let weight: Font.Weight?
    let lines: Int
    let smallest: Double?
    let yields: Bool
    let neverCut: Bool

    func body(content: Content) -> some View {
        content
            .font(shared.theme.font(size: role.size(scale), weight: weight ?? role.weight, arabic: language == .ar))
            .monospacedDigit()
            .lineLimit(lines)
            .minimumScaleFactor(neverCut ? 0.5 : role.shrink(smallest ?? (lines == 1 ? 0.6 : 0.8), scale))
            // Text gives way to its line's width only. Squeezed in height it is cut instead: "1.…" for 1.8K.
            .fixedSize(horizontal: false, vertical: !yields)
    }
}

extension View {
    /// `lines` goes in here: a line limit around this one would do nothing.
    /// `smallest` is how far the text may shrink before it is cut. A text that `yields` also loses lines when the widget is
    /// too low. One that is `neverCut` may also get smaller than it is at the default text size.
    public func widgetText(
        _ role: WidgetTextRole, weight: Font.Weight? = nil, lines: Int = 1, smallest: Double? = nil, yields: Bool = false,
        neverCut: Bool = false
    ) -> some View {
        modifier(
            WidgetTextStyle(
                role: role, weight: weight, lines: lines, smallest: smallest, yields: yields, neverCut: neverCut))
    }

    /// A channel's name. A long one is cut while it can still be read.
    public func widgetChannelText(_ role: WidgetTextRole) -> some View { widgetText(role, smallest: 0.85) }
}

extension EnvironmentValues {
    /// Off in pictures: a `Link` is drawn only by the system that opens it.
    @Entry public var hasWidgetLinks = true
}

/// The one large number, with its unit ("K", "hr", «ألف») small and quiet beside it.
public struct WidgetFigure: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.l10n) private var l10n
    @Environment(\.widgetTextScale) private var scale
    let text: String
    var role: WidgetTextRole = .figure
    /// In large text too it grows smaller before it is cut: "$202.…" is another amount.
    var neverCut = false

    public init(text: String, role: WidgetTextRole = .figure, neverCut: Bool = false) {
        self.text = text
        self.role = role
        self.neverCut = neverCut
    }

    public var body: some View {
        Text(attributed)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(neverCut ? 0.4 : role.shrink(0.5, scale))
            .fixedSize(horizontal: false, vertical: scale > 1)
            .foregroundStyle(Fanous.textPrimary)
            .widgetAccentable()
    }

    private var attributed: AttributedString {
        let size = role.size(scale)
        let arabic = l10n.language == .ar
        return Self.parts(text).reduce(into: AttributedString()) { result, part in
            var run = AttributedString(part.text)
            run.font = shared.theme.font(
                size: part.isUnit ? size * 0.5 : size, weight: part.isUnit ? .semibold : .bold, arabic: arabic)
            if part.isUnit { run.foregroundColor = Color(shared.theme.colors.textSecondary) }
            result.append(run)
        }
    }

    struct Part: Equatable {
        var text: String
        var isUnit: Bool
    }

    /// The digits (with their decimal mark and colon) and what is around them. A number that is only a word, «ألفان»,
    /// is all number.
    nonisolated static func parts(_ text: String) -> [Part] {
        guard text.contains(where: \.isNumber) else { return [Part(text: text, isUnit: false)] }
        return text.reduce(into: [Part]()) { parts, character in
            let isUnit = !(character.isNumber || ".,٫:".contains(character))
            if parts.last?.isUnit == isUnit {
                parts[parts.count - 1].text.append(character)
            } else {
                parts.append(Part(text: String(character), isUnit: isUnit))
            }
        }
    }
}

/// The chart's colours in the site theme: gold that keeps enough contrast on both backgrounds.
public struct WidgetGold {
    public let line: Color
    public let deep: Color
    public let ghost: Color
    public let rule: Color

    public init(_ theme: FanousTheme) {
        line = Color(theme.isDark ? theme.colors.live : theme.colors.accent)
        deep = Color(theme.colors.accent)
        ghost = Color(theme.colors.textMuted)
        rule = Color(theme.colors.divider)
    }
}
