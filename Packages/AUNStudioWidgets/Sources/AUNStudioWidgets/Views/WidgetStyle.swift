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

extension StudioWidgetKind {
    /// The sizes of the spec, plus the Lock Screen for the widgets with one number to show there.
    public var sizes: [WidgetSize] {
        switch self {
        case .overview: [.small, .medium, .large]
        case .views: [.small, .medium, .large, .circular, .rectangular, .inline]
        case .subscribers, .watchTime, .live: [.small, .medium, .circular, .rectangular, .inline]
        case .latest, .topVideos, .audience: [.medium, .large]
        }
    }
}

/// The text sizes of a widget at the default text size. A widget is a fixed box, so they are smaller than the app's
/// roles; they grow with the person's text size and give way to one another inside the box.
enum WidgetTextRole {
    case figure, largeFigure, value, title, body, note

    var size: Double {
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
}

private struct WidgetTextStyle: ViewModifier {
    @Environment(\.fanous) private var theme
    @Environment(\.l10n) private var l10n
    @ScaledMetric(relativeTo: .body) private var hundred: CGFloat = 100
    let role: WidgetTextRole
    let weight: Font.Weight?
    let lines: Int
    let smallest: Double?

    func body(content: Content) -> some View {
        content
            .font(theme.font(size: role.size * hundred / 100, weight: weight ?? role.weight, arabic: l10n.language == .ar))
            .monospacedDigit()
            .lineLimit(lines)
            .minimumScaleFactor(smallest ?? (lines == 1 ? 0.6 : 0.8))
    }
}

extension View {
    /// `lines` goes in here: a line limit around this one would do nothing.
    /// `smallest` is how far the text may shrink before it is cut.
    func widgetText(
        _ role: WidgetTextRole, weight: Font.Weight? = nil, lines: Int = 1, smallest: Double? = nil
    ) -> some View {
        modifier(WidgetTextStyle(role: role, weight: weight, lines: lines, smallest: smallest))
    }

    /// A channel's name. A long one is cut while it can still be read.
    func widgetChannelText(_ role: WidgetTextRole) -> some View { widgetText(role, smallest: 0.85) }
}

extension EnvironmentValues {
    /// Off in pictures: a `Link` is drawn only by the system that opens it.
    @Entry var hasWidgetLinks = true
}

/// The one large number, with its unit ("K", "hr", «ألف») small and quiet beside it.
struct WidgetFigure: View {
    @Environment(\.fanous) private var theme
    @Environment(\.l10n) private var l10n
    @ScaledMetric(relativeTo: .body) private var hundred: CGFloat = 100
    let text: String
    var role: WidgetTextRole = .figure

    var body: some View {
        Text(attributed)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(Fanous.textPrimary)
            .widgetAccentable()
    }

    private var attributed: AttributedString {
        let size = role.size * hundred / 100
        let arabic = l10n.language == .ar
        return Self.parts(text).reduce(into: AttributedString()) { result, part in
            var run = AttributedString(part.text)
            run.font = theme.font(size: part.isUnit ? size * 0.5 : size, weight: part.isUnit ? .semibold : .bold, arabic: arabic)
            if part.isUnit { run.foregroundColor = Color(theme.colors.textSecondary) }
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
struct WidgetGold {
    let line: Color
    let deep: Color
    let ghost: Color
    let rule: Color

    init(_ theme: FanousTheme) {
        line = Color(theme.isDark ? theme.colors.live : theme.colors.accent)
        deep = Color(theme.colors.accent)
        ghost = Color(theme.colors.textMuted)
        rule = Color(theme.colors.divider)
    }
}
