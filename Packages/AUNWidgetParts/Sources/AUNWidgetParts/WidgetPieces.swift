import AUNCoreBridge
import AUNDesign
import SwiftUI
import WidgetKit

/// The app's language, its direction and the site theme, for the content and for the background, which WidgetKit draws
/// apart from it.
public struct WidgetLook: ViewModifier {
    let language: AppLanguage
    let theme: WidgetTheme

    public init(language: AppLanguage, theme: FanousTheme) {
        self.language = language
        self.theme = WidgetTheme(theme)
    }

    public func body(content: Content) -> some View {
        content
            .environment(\.fanous, theme.theme)
            .environment(\.widgetTheme, theme)
            .environment(\.l10n, L10n(language))
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
    }
}

/// "▲ 14%": the change against the period before. The arrow says the direction without the colour.
public struct WidgetChange: View {
    @Environment(\.l10n) private var l10n
    let change: Double
    var role: WidgetTextRole = .title

    public init(change: Double, role: WidgetTextRole = .title) {
        self.change = change
        self.role = role
    }

    public var body: some View {
        // A change that rounds to 0 % has no direction.
        let isShown = (abs(change) * 100).rounded() > 0
        WidgetArrow(text: DisplayFormat.percent(abs(change), l10n.language), rises: isShown ? change > 0 : nil, role: role)
    }
}

public struct WidgetArrow: View {
    @Environment(\.widgetTextScale) private var scale
    let text: String
    /// Nil when nothing changed.
    let rises: Bool?
    var role: WidgetTextRole = .title

    public init(text: String, rises: Bool?, role: WidgetTextRole = .title) {
        self.text = text
        self.rises = rises
        self.role = role
    }

    public var body: some View {
        HStack(spacing: 3) {
            if let rises {
                Image(systemName: rises ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").imageScale(.small)
                    .font(.system(size: role.size(scale) * 0.7))
            }
            Text(text).widgetText(role)
        }
        .foregroundStyle(style)
    }

    private var style: AnyShapeStyle {
        switch rises {
        case true?: AnyShapeStyle(Fanous.successText)
        case false?: AnyShapeStyle(Fanous.errorText)
        case nil: AnyShapeStyle(Fanous.textSecondary)
        }
    }
}

/// A quiet label over its value.
public struct WidgetStat: View {
    let label: String
    let value: String
    var note: String?

    public init(label: String, value: String, note: String? = nil) {
        self.label = label
        self.value = value
        self.note = note
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) { figures }
                VStack(alignment: .leading, spacing: 0) { figures }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var figures: some View {
        Text(value).widgetText(.title).foregroundStyle(Fanous.textPrimary).layoutPriority(1)
        if let note { Text(note).widgetText(.note).foregroundStyle(Fanous.textMuted) }
    }
}

/// A named share as a gold bar on its track.
public struct WidgetShareBar: View {
    @Environment(\.widgetTheme) private var shared
    /// 0–1.
    let share: Double
    /// Red: over, or heading over, what it is measured against.
    let isAlert: Bool

    public init(share: Double, isAlert: Bool = false) {
        self.share = share
        self.isAlert = isAlert
    }

    public var body: some View {
        let gold = WidgetGold(shared.theme)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(gold.ghost.opacity(0.25))
                Capsule()
                    .fill(
                        isAlert
                            ? AnyShapeStyle(Fanous.errorText)
                            : AnyShapeStyle(
                                LinearGradient(colors: [gold.deep, gold.line], startPoint: .leading, endPoint: .trailing))
                    )
                    .frame(width: max(share > 0 ? 4 : 0, proxy.size.width * min(1, share)))
                    .widgetAccentable()
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

public struct WidgetDivider: View {
    public init() {}

    public var body: some View { Rectangle().fill(Fanous.divider).frame(height: 1).accessibilityHidden(true) }
}
