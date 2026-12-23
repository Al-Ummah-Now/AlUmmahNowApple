import AUNCoreBridge
import AUNDesign
import SwiftUI
import WidgetKit

/// Any Studio widget in any size, in the app's language and site theme.
public struct StudioWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let need: WidgetNeed
    let size: WidgetSize
    let snapshot: WidgetSnapshot?
    let now: Date
    let art: @Sendable (String) -> URL?
    /// Nil follows the person's text size.
    var textScale: Double?

    /// `art` gives the file of a saved thumbnail.
    public init(
        need: WidgetNeed, size: WidgetSize, snapshot: WidgetSnapshot?, now: Date, art: @escaping @Sendable (String) -> URL?
    ) {
        self.need = need
        self.size = size
        self.snapshot = snapshot
        self.now = now
        self.art = art
    }

    /// Before Studio wrote anything there is only the phone's language to go by.
    private var language: AppLanguage { snapshot?.language ?? .device() }

    private var theme: FanousTheme {
        FanousTheme(snapshot.flatMap { FanousThemeID(rawValue: $0.themeID) } ?? .fallback, dark: colorScheme == .dark)
    }

    public var body: some View {
        content
            .containerBackground(for: .widget) {
                if !size.isAccessory {
                    WidgetGround(kind: need.kind, size: size).modifier(look).modifier(WidgetTextScale(fixed: textScale))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
            }
            .widgetURL(need.link(snapshot))
            .modifier(look)
            .modifier(WidgetTextScale(fixed: textScale))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var look: WidgetLook { WidgetLook(language: language, theme: theme) }

    private var state: WidgetState { WidgetState.of(snapshot, need: need) }

    private var context: WidgetContext? {
        guard let snapshot, case .ready(let channel) = state else { return nil }
        return WidgetContext(
            kind: need.kind, period: need.period, channel: channel, snapshot: snapshot, now: now, l10n: L10n(language), art: art)
    }

    @ViewBuilder private var content: some View {
        if size.isAccessory {
            AccessoryWidget(state: state, kind: need.kind, context: context, size: size).modifier(Spoken(text: spoken))
        } else if let context {
            if need.kind == .topVideos {
                // Its rows are links of their own, so they stay separate elements.
                filled(context)
            } else {
                filled(context).modifier(Spoken(text: spoken))
            }
        } else {
            WidgetMessage(state: state, kind: need.kind, channel: channelName, isSmall: size == .small)
        }
    }

    private var spoken: String {
        if let context { return WidgetSpeech.text(context) }
        let l10n = L10n(language)
        return DisplayFormat.meta(
            [l10n("widget.\(need.kind.name).title"), channelName, l10n(state.key ?? "widget.state.waiting")], language)
    }

    /// For the widgets without numbers: which of several channels has none.
    private var channelName: String? {
        guard let snapshot, snapshot.hasSeveralChannels else { return nil }
        return snapshot.channel(need.channelID)?.displayName(language)
    }

    @ViewBuilder private func filled(_ context: WidgetContext) -> some View {
        let channel = context.channel
        switch need.kind {
        case .overview:
            if let numbers = channel.days?.numbers(need.period) { OverviewWidget(context: context, numbers: numbers, size: size) }
        case .views, .subscribers, .watchTime:
            if let numbers = channel.days?.numbers(need.period) { MetricWidget(context: context, numbers: numbers, size: size) }
        case .latest:
            if let video = channel.latest?.video { LatestWidget(context: context, video: video, size: size) }
        case .topVideos:
            TopVideosWidget(context: context, videos: channel.top[need.period.rawValue]?.videos ?? [], size: size)
        case .audience:
            if let audience = channel.audience[need.period.rawValue] {
                AudienceWidget(context: context, audience: audience, size: size)
            }
        case .live:
            if let live = channel.live { LiveWidget(context: context, live: live, size: size) }
        }
    }
}

/// The app's language, its direction and the site theme, for the content and for the background, which WidgetKit draws
/// apart from it.
struct WidgetLook: ViewModifier {
    let language: AppLanguage
    let theme: FanousTheme

    func body(content: Content) -> some View {
        content
            .environment(\.fanous, theme)
            .environment(\.widgetTheme, WidgetTheme(theme))
            .environment(\.l10n, L10n(language))
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
    }
}

/// One spoken sentence for the whole widget in place of its small parts.
private struct Spoken: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        content.accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

/// The states without numbers: what the widget is, and one plain sentence.
struct WidgetMessage: View {
    @Environment(\.l10n) private var l10n
    let state: WidgetState
    let kind: StudioWidgetKind
    var channel: String?
    var isSmall = false
    @Environment(\.widgetTextScale) private var scale

    var body: some View {
        WidgetFit(steps: 1) { step in
            lines(step).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DisplayFormat.meta([title, channel, message], l10n.language))
    }

    private func lines(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: kind.icon).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                Group {
                    if isSmall, let channel {
                        Text(channel).widgetChannelText(.title)
                    } else {
                        Text(title).widgetText(.title)
                    }
                }
                .foregroundStyle(Fanous.textPrimary).layoutPriority(1)
                Spacer(minLength: 0)
                if !isSmall, let channel { Text(channel).widgetChannelText(.note).foregroundStyle(Fanous.textSecondary) }
            }
            Spacer(minLength: 0)
            if step == 0 { Image(systemName: state.icon).font(.system(size: 22)).foregroundStyle(Fanous.textMuted) }
            Text(message).widgetText(.body, lines: scale > 1 ? 8 : 5).foregroundStyle(Fanous.textSecondary)
        }
    }

    private var title: String { l10n("widget.\(kind.name).title") }
    private var message: String { l10n(state.key ?? "widget.state.waiting") }
}
