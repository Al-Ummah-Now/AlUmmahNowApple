import AUNCoreBridge
import AUNDesign
import SwiftUI
import WidgetKit

/// What one drawing of a widget works from.
struct WidgetContext {
    let kind: StudioWidgetKind
    let period: AnalyticsRange
    let channel: WidgetChannel
    let snapshot: WidgetSnapshot
    let now: Date
    let l10n: L10n
    let art: @Sendable (String) -> URL?

    var language: AppLanguage { l10n.language }
    var need: WidgetNeed { WidgetNeed(kind: kind, channelID: channel.id, period: period) }
    var readAt: Date { channel.readAt(need) ?? now }
    var isOld: Bool { now.timeIntervalSince(readAt) > snapshot.frequency.oldAfter }
    var channelName: String { channel.displayName(language) }
    /// The channel's name leads a small widget once there are several; its kind is then told by the icon and the line under
    /// the number.
    var namesChannel: Bool { snapshot.hasSeveralChannels }
    var title: String { l10n("widget.\(kind.name).title") }
    var picture: URL? { namesChannel ? channel.picture.flatMap(art) : nil }
    var days: String { DisplayFormat.days(period.rawValue, l10n) }
    var lastDays: String { l10n("widget.period", days) }

    /// "5:24 PM", with the day when it is not today.
    var readTime: String {
        let time = DisplayFormat.date(readAt, .dateTime.hour().minute(), language)
        guard !DisplayFormat.gregorian.isDate(readAt, inSameDayAs: now) else { return time }
        return DisplayFormat.shortDay(readAt, language, now: now) + (language == .ar ? "، " : ", ") + time
    }

    /// "Updated 5:24 PM", or "Numbers from 22 Dec, 5:24 PM" once they are old.
    var freshness: String { l10n(isOld ? "widget.from" : "widget.updated", readTime) }

    func videoLink(_ id: String) -> URL? {
        StudioLink(channelID: channel.id, section: .analytics, videoID: id).url(host: snapshot.host)
    }
}

/// The widget's name with its icon, the period quietly beside it, and the channel on the far side. Without room for a far
/// side (`showsChannel` off) the channel takes the name's place once there are several.
struct WidgetHeader: View {
    let context: WidgetContext
    var showsPeriod = true
    var showsChannel = true
    @Environment(\.widgetTextScale) private var scale

    var body: some View {
        if scale > 1, !context.namesChannel {
            // The only channel's name is no news, and the icon says what the title does: they go before a word is cut.
            ViewThatFits(in: .horizontal) {
                if showsChannel { line(showsChannel: true) }
                line(showsChannel: false)
                line(showsChannel: false, showsIcon: false)
            }
        } else {
            line(showsChannel: showsChannel)
        }
    }

    private func line(showsChannel: Bool, showsIcon: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showsIcon {
                Image(systemName: context.kind.icon).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                    .widgetAccentable()
            }
            Group {
                if context.namesChannel, !showsChannel {
                    Text(context.channelName).widgetChannelText(.title)
                } else {
                    Text(context.title).widgetText(.title)
                }
            }
            .foregroundStyle(Fanous.textPrimary).layoutPriority(2)
            if showsPeriod {
                Text(context.lastDays).widgetText(.note).foregroundStyle(Fanous.textSecondary).layoutPriority(1)
            }
            Spacer(minLength: 0)
            if showsChannel {
                HStack(spacing: 4) {
                    if let picture = context.picture { WidgetPicture(url: picture, side: 16) }
                    Text(context.channelName).widgetChannelText(.note).foregroundStyle(Fanous.textSecondary)
                }
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
        }
    }
}

/// A channel's picture as a small circle.
struct WidgetPicture: View {
    let url: URL
    let side: CGFloat

    var body: some View {
        if let image = WidgetArt.image(url) {
            image.resizable().scaledToFill().frame(width: side, height: side).clipShape(Circle()).accessibilityHidden(true)
        }
    }
}

/// The time of the numbers. Old ones carry a sign, so the difference is not only a word.
struct WidgetFreshness: View {
    let context: WidgetContext
    /// Only the time, for the small widget.
    var short = false

    var body: some View {
        HStack(spacing: 3) {
            if context.isOld { Image(systemName: "clock.arrow.circlepath") }
            Text(short ? context.readTime : context.freshness)
        }
        .widgetText(.note)
        .foregroundStyle(context.isOld ? AnyShapeStyle(Fanous.accent) : AnyShapeStyle(Fanous.textMuted))
    }
}

/// The small widget's last line: the period, when it has no other place, and the time. Old numbers need the whole line for
/// their time, so the period stands higher up then.
struct WidgetSmallFooter: View {
    let context: WidgetContext

    var body: some View {
        HStack(spacing: 6) {
            if context.namesChannel, context.kind.hasPeriod, !context.isOld {
                Text(context.days).widgetText(.note).foregroundStyle(Fanous.textMuted)
            }
            Spacer(minLength: 0)
            WidgetFreshness(context: context, short: true).layoutPriority(1)
        }
    }
}

/// "▲ 14%": the change against the period before. The arrow says the direction without the colour.
struct WidgetChange: View {
    @Environment(\.l10n) private var l10n
    let change: Double
    var role: WidgetTextRole = .title

    var body: some View {
        // A change that rounds to 0 % has no direction.
        let isShown = (abs(change) * 100).rounded() > 0
        WidgetArrow(text: DisplayFormat.percent(abs(change), l10n.language), rises: isShown ? change > 0 : nil, role: role)
    }
}

struct WidgetArrow: View {
    @Environment(\.widgetTextScale) private var scale
    let text: String
    /// Nil when nothing changed.
    let rises: Bool?
    var role: WidgetTextRole = .title

    var body: some View {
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

/// The first day, the time of the numbers, and today's count under a chart.
struct WidgetChartFooter: View {
    @Environment(\.widgetTextScale) private var scale
    let context: WidgetContext
    let numbers: WidgetNumbers
    let metric: WidgetMetric

    var body: some View {
        if scale > 1 {
            // The time of the numbers is never cut: the days beside it make room.
            ViewThatFits(in: .horizontal) {
                line()
                line(showsFirst: false)
                line(showsFirst: false, showsLast: false)
            }
        } else {
            line()
        }
    }

    private func line(showsFirst: Bool = true, showsLast: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if showsFirst, let first = numbers.days.first?.start {
                Text(ChartScale.day(first, context.language)).foregroundStyle(Fanous.textMuted)
            }
            if showsFirst || !showsLast { Spacer(minLength: 0) }
            WidgetFreshness(context: context)
            if showsLast { Spacer(minLength: 0) }
            if showsLast, let last = numbers.days.last {
                Text(lastDay(last)).fontWeight(.semibold).foregroundStyle(Fanous.textSecondary)
            }
        }
        .widgetText(.note)
    }

    private func lastDay(_ day: WidgetDay) -> String {
        let value = metric.text(metric.value(day), context.language)
        guard let start = day.start else { return value }
        return day.isOpen(at: context.now)
            ? context.l10n("widget.today", value)
            : context.l10n("widget.day", ChartScale.day(start, context.language), value)
    }
}

/// A quiet label over its value.
struct WidgetStat: View {
    let label: String
    let value: String
    var note: String?

    var body: some View {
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
struct WidgetShareBar: View {
    @Environment(\.widgetTheme) private var shared
    /// 0–1.
    let share: Double

    var body: some View {
        let gold = WidgetGold(shared.theme)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(gold.ghost.opacity(0.25))
                Capsule().fill(LinearGradient(colors: [gold.deep, gold.line], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(share > 0 ? 4 : 0, proxy.size.width * min(1, share)))
                    .widgetAccentable()
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

struct WidgetDivider: View {
    var body: some View { Rectangle().fill(Fanous.divider).frame(height: 1).accessibilityHidden(true) }
}

/// A saved thumbnail, or the theme's pattern when the video has none.
struct WidgetArt: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.layoutDirection) private var direction
    let url: URL?
    var radius: CGFloat = 8

    var body: some View {
        LinearGradient(
            colors: [Color(shared.theme.colors.surfaceRaised), Color(shared.theme.colors.heroStart)], startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            if let image = url.flatMap(Self.image) {
                if #available(iOS 18.0, macOS 15.0, *) {
                    image.resizable().widgetAccentedRenderingMode(.desaturated).scaledToFill()
                } else {
                    image.resizable().scaledToFill()
                }
            } else {
                StarPattern(color: Color(shared.theme.colors.primary), rtl: direction == .rightToLeft).opacity(0.5)
                Image(systemName: "play.fill").foregroundStyle(Fanous.accent)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay {
            RoundedRectangle(cornerRadius: radius).strokeBorder(Color(shared.theme.colors.primary).opacity(0.35), lineWidth: 0.7)
        }
        .accessibilityHidden(true)
    }

    static func image(_ url: URL) -> Image? {
        #if canImport(UIKit)
            UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #else
            NSImage(contentsOf: url).map(Image.init(nsImage:))
        #endif
    }
}

extension WidgetMetric {
    /// The short form the Analytics page's chart uses.
    func text(_ value: Double, _ language: AppLanguage) -> String {
        self == .watchTime ? ChartScale.watchTime(value, language) : ChartScale.compact(value, language)
    }
}

extension WidgetDay {
    /// The day (UTC) is not over at `now`.
    func isOpen(at now: Date) -> Bool { start.map { now.timeIntervalSince($0) < 24 * 3600 } ?? false }
}
