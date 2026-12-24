import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// Views, Subscribers and Watch time: one number, its change and its days.
struct MetricWidget: View {
    @Environment(\.l10n) private var l10n
    let context: WidgetContext
    let numbers: WidgetNumbers
    let size: WidgetSize

    private var metric: WidgetMetric { context.kind.metric }

    var body: some View {
        WidgetFit(steps: size == .large ? 2 : 1) { step in
            switch size {
            case .medium: medium(step)
            case .large: large(step)
            default: small(step)
            }
        }
    }

    /// The channel's subscribers; otherwise the period's sum.
    private var figure: String {
        metric == .subscribers
            ? DisplayFormat.count(context.channel.days?.subscribers ?? 0, l10n.language)
            : metric.text(numbers.total(metric), l10n.language)
    }

    private var style: WidgetChart.Style { metric == .subscribers || size == .small ? .bars : .area }

    private var chart: WidgetChart {
        WidgetChart(values: numbers.values(metric), style: style, lastIsOpen: numbers.lastIsOpen(at: context.now))
    }

    private func small(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WidgetHeader(context: context, showsPeriod: false, showsChannel: false)
            WidgetFigure(text: figure)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if context.namesChannel { note(context.title) }
                changeMark(.body)
                if !context.namesChannel || context.isOld { note(context.days) }
            }
            if step == 0 { chart.frame(minHeight: 16, maxHeight: .infinity).padding(.top, 2) } else { Spacer(minLength: 0) }
            WidgetSmallFooter(context: context)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).widgetText(.note).foregroundStyle(Fanous.textSecondary)
    }

    @ViewBuilder private func changeMark(_ role: WidgetTextRole) -> some View {
        if metric == .subscribers {
            let gained = Int(numbers.total(.subscribers))
            WidgetArrow(text: DisplayFormat.count(gained, l10n.language), rises: gained > 0 ? true : nil, role: role)
        } else if let change = numbers.change(metric) {
            WidgetChange(change: change, role: role)
        }
    }

    private func medium(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            WidgetHeader(context: context)
            numberRow(.figure)
            if step == 0 { chart.frame(minHeight: 18, maxHeight: .infinity) } else { Spacer(minLength: 0) }
            WidgetChartFooter(context: context, numbers: numbers, metric: metric)
        }
    }

    private func numberRow(_ role: WidgetTextRole) -> some View {
        HStack(alignment: .center, spacing: 8) {
            WidgetFigure(text: figure, role: role).layoutPriority(1)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                changeMark(.title)
                Text(besideNote).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            }
        }
    }

    /// What stands under the change.
    private var besideNote: String {
        switch metric {
        case .subscribers: l10n("widget.gained", context.days)
        case .watchTime:
            numbers.averageView.map { l10n("widget.averageView", DisplayFormat.duration($0, l10n.language)) } ?? context.days
        case .views:
            numbers.previousTotal(.views).map { l10n("widget.before", metric.text($0, l10n.language)) } ?? context.days
        }
    }

    // MARK: Large

    /// A day's average. A fraction only says something about a small one.
    private var average: Double {
        let average = numbers.average(metric)
        return average < 10 ? average : average.rounded()
    }

    private func large(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetHeader(context: context)
            numberRow(.largeFigure)
            if let best = numbers.best(metric) {
                Text(metric.text(metric.value(best), l10n.language)).widgetText(.note).foregroundStyle(Fanous.textMuted)
            }
            WidgetChart(
                values: numbers.values(metric), previous: numbers.previous?.map(metric.value),
                lastIsOpen: numbers.lastIsOpen(at: context.now), showsTop: true
            )
            .frame(minHeight: 40, maxHeight: .infinity)
            WidgetChartFooter(context: context, numbers: numbers, metric: metric)
            if step < 2 {
                WidgetDivider().padding(.vertical, 3)
                stats
            }
            if step == 0, numbers.days.count > 7 {
                WeekdayBars(context: context, numbers: numbers, metric: metric).padding(.top, 4)
            }
        }
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: 12) {
            if let best = numbers.best(metric), let day = best.start {
                WidgetStat(
                    label: l10n("widget.best"), value: metric.text(metric.value(best), l10n.language),
                    note: ChartScale.day(day, l10n.language))
            }
            WidgetStat(label: l10n("widget.average"), value: metric.text(average, l10n.language))
            if let average = numbers.averageView {
                WidgetStat(label: l10n("studio.analytics.averageView"), value: DisplayFormat.duration(average, l10n.language))
            }
        }
    }
}

/// The average of each day of the week: which days the channel is watched most.
struct WeekdayBars: View {
    @Environment(\.widgetTheme) private var shared
    @Environment(\.l10n) private var l10n
    @Environment(\.widgetTextScale) private var scale
    let context: WidgetContext
    let numbers: WidgetNumbers
    let metric: WidgetMetric

    var body: some View {
        let gold = WidgetGold(shared.theme)
        let days = numbers.weekdays(metric, now: context.now)
        let top = days.map(\.average).max() ?? 0
        VStack(alignment: .leading, spacing: 3) {
            Text(l10n("widget.weekdays")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.weekday) { day in
                    VStack(spacing: 2) {
                        GeometryReader { proxy in
                            let share = top > 0 ? day.average / top : 0
                            RoundedRectangle(cornerRadius: 3)
                                .fill(day.average == top && top > 0 ? gold.line : gold.ghost.opacity(0.45))
                                .frame(height: max(2, proxy.size.height * share))
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        Text(DisplayFormat.weekday(day.weekday, l10n.language)).widgetText(.note)
                            .foregroundStyle(Fanous.textMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(height: 62 * max(1, scale))
    }
}

/// The channel at a glance: views first, then subscribers and watch time.
struct OverviewWidget: View {
    @Environment(\.l10n) private var l10n
    let context: WidgetContext
    let numbers: WidgetNumbers
    let size: WidgetSize

    private var isOpen: Bool { numbers.lastIsOpen(at: context.now) }
    private var subscribers: Int { context.channel.days?.subscribers ?? 0 }
    private var gained: Int { Int(numbers.total(.subscribers)) }

    var body: some View {
        WidgetFit(steps: size == .large ? 1 : 2) { step in
            switch size {
            case .medium: medium(step)
            case .large: large(step)
            default: small(step)
            }
        }
    }

    private func value(_ metric: WidgetMetric) -> String {
        metric == .subscribers
            ? DisplayFormat.count(subscribers, l10n.language) : metric.text(numbers.total(metric), l10n.language)
    }

    @ViewBuilder private func mark(_ metric: WidgetMetric, _ role: WidgetTextRole) -> some View {
        if metric == .subscribers {
            WidgetArrow(text: DisplayFormat.count(gained, l10n.language), rises: gained > 0 ? true : nil, role: role)
        } else if let change = numbers.change(metric) {
            WidgetChange(change: change, role: role)
        }
    }

    private func small(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: context.kind.icon).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                Text(context.channelName).widgetChannelText(.title).foregroundStyle(Fanous.textPrimary)
            }
            WidgetFigure(text: value(.views))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(l10n("studio.analytics.views")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                mark(.views, .note)
                if context.isOld { Text(context.days).widgetText(.note).foregroundStyle(Fanous.textMuted) }
            }
            Spacer(minLength: step == 0 ? 2 : 0)
            if step < 2 {
                WidgetDivider()
                Spacer(minLength: step == 0 ? 2 : 0)
                line(.subscribers)
            }
            if step == 0 { line(.watchTime) }
            HStack(spacing: 6) {
                if !context.isOld { Text(context.days).widgetText(.note).foregroundStyle(Fanous.textMuted) }
                Spacer(minLength: 0)
                WidgetFreshness(context: context, short: true)
            }
        }
    }

    private func line(_ metric: WidgetMetric) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(l10n(metric.titleKey)).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            Spacer(minLength: 0)
            Text(value(metric)).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.textPrimary).layoutPriority(1)
        }
    }

    private func medium(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(l10n("studio.analytics.views")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                        mark(.views, .body)
                    }
                    WidgetFigure(text: value(.views))
                    if step < 2 {
                        WidgetChart(values: numbers.values(.views), lastIsOpen: isOpen)
                            .frame(minHeight: 18, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle().fill(Fanous.divider).frame(width: 1)
                VStack(alignment: .leading, spacing: 6) {
                    side(.subscribers)
                    if step == 0 { side(.watchTime) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(context.lastDays).widgetText(.note).foregroundStyle(Fanous.textMuted)
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    /// The channel's name leads here: the widget is about the whole of it.
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: context.kind.icon).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                .widgetAccentable()
            if let picture = context.picture { WidgetPicture(url: picture, side: 18) }
            Text(context.channelName).widgetChannelText(.title).foregroundStyle(Fanous.textPrimary)
            Spacer(minLength: 0)
        }
    }

    private func side(_ metric: WidgetMetric) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(l10n(metric.titleKey)).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value(metric)).widgetText(.value).foregroundStyle(Fanous.textPrimary).layoutPriority(1)
                mark(metric, .body)
            }
        }
        .frame(maxHeight: .infinity, alignment: .leading)
    }

    private func large(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            band(.views, .largeFigure, .area)
            WidgetDivider()
            band(.subscribers, .figure, .bars)
            if step == 0 {
                WidgetDivider()
                band(.watchTime, .figure, .area)
            }
            HStack {
                Text(context.lastDays).widgetText(.note).foregroundStyle(Fanous.textMuted)
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private func band(_ metric: WidgetMetric, _ role: WidgetTextRole, _ style: WidgetChart.Style) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(l10n(metric.titleKey)).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                WidgetFigure(text: value(metric), role: role)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    mark(metric, .body)
                    Text(note(metric)).widgetText(.note).foregroundStyle(Fanous.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WidgetChart(
                values: numbers.values(metric), previous: style == .area ? numbers.previous?.map(metric.value) : nil,
                style: style,
                lastIsOpen: isOpen
            )
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private func note(_ metric: WidgetMetric) -> String {
        if metric == .subscribers { return l10n("widget.gained", context.days) }
        return numbers.previousTotal(metric).map { l10n("widget.before", metric.text($0, l10n.language)) } ?? ""
    }
}

extension WidgetMetric {
    var titleKey: String {
        switch self {
        case .views: "studio.analytics.views"
        case .subscribers: "studio.analytics.subscribers"
        case .watchTime: "studio.analytics.watchTime"
        }
    }
}

extension StudioWidgetKind {
    /// The number a widget with one number shows.
    var metric: WidgetMetric {
        switch self {
        case .subscribers: .subscribers
        case .watchTime: .watchTime
        default: .views
        }
    }
}
