import AUNCoreBridge
import AUNDesign
import Foundation

/// What a screen reader says for a widget: its name, channel and period, the numbers in full, and their time.
enum WidgetSpeech {
    static func text(_ context: WidgetContext) -> String {
        let l10n = context.l10n
        let lead = [
            l10n("widget.\(context.kind.name).title"), context.channelName, context.kind.hasPeriod ? context.lastDays : nil,
        ]
        return DisplayFormat.meta(lead + facts(context) + [context.freshness], l10n.language)
    }

    private static func facts(_ context: WidgetContext) -> [String?] {
        let (l10n, language, channel) = (context.l10n, context.language, context.channel)
        switch context.kind {
        case .overview:
            guard let numbers = channel.days?.numbers(context.period) else { return [] }
            return WidgetMetric.allCases.flatMap { metric(context, numbers, $0) }
        case .views, .subscribers, .watchTime:
            guard let numbers = channel.days?.numbers(context.period) else { return [] }
            return metric(context, numbers, context.kind.metric)
        case .latest:
            guard let video = channel.latest?.video else { return [] }
            return [
                video.displayTitle(language), DisplayFormat.views(video.views, l10n),
                named(l10n("studio.analytics.likes"), DisplayFormat.count(video.likes, language)),
                DisplayFormat.comments(video.comments, l10n),
                channel.days?.averageViews.map { l10n("widget.usual", DisplayFormat.views($0, l10n)) },
            ]
        case .topVideos: return []
        case .audience:
            return (channel.audience[context.period.rawValue]?.countries ?? []).map {
                named(AudienceWidget.country($0, l10n), DisplayFormat.percent($0.share, language))
            }
        case .live:
            let facts = AccessoryWidget.Facts(context: context, channel: channel)
            let title = channel.live?.isCurrent(at: context.now) == true ? channel.live?.onAir?.title : nil
            return [title ?? channel.live?.upcoming.first { $0.starts > context.now }?.title, facts.value, facts.detail]
        }
    }

    private static func metric(_ context: WidgetContext, _ numbers: WidgetNumbers, _ metric: WidgetMetric) -> [String?] {
        let (l10n, language) = (context.l10n, context.language)
        let value =
            metric == .subscribers
            ? DisplayFormat.number(context.channel.days?.subscribers ?? 0, language)
            : metric == .views
                ? DisplayFormat.number(Int(numbers.total(.views)), language)
                : ChartScale.watchTime(numbers.total(.watchTime), language)
        let gained =
            metric == .subscribers
            ? named(l10n("studio.analytics.newSubscribers"), DisplayFormat.number(Int(numbers.total(.subscribers)), language))
            : nil
        let change = numbers.change(metric).map {
            l10n("studio.analytics.change", DisplayFormat.percent($0, language, signed: true))
        }
        return [named(l10n(metric.titleKey), value), gained, change]
    }

    private static func named(_ name: String, _ value: String) -> String { "\(name): \(value)" }
}
