import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI
import WidgetKit

/// The Lock Screen sizes: one number in the system's own colour and font size.
struct AccessoryWidget: View {
    @Environment(\.l10n) private var l10n
    let state: WidgetState
    let kind: StudioWidgetKind
    let context: WidgetContext?
    let size: WidgetSize

    var body: some View {
        if let context, case .ready(let channel) = state {
            content(Facts(context: context, channel: channel))
        } else if size == .rectangular {
            Label(l10n(state.key ?? "widget.state.waiting"), systemImage: state.icon).font(.caption).lineLimit(3)
        } else {
            Label(l10n("widget.\(kind.name).title"), systemImage: state.icon).labelStyle(.iconOnly).font(.title3)
        }
    }

    /// What there is to say in so little room.
    struct Facts {
        var value: String
        var detail: String
        var values: [Double] = []
        var lastIsOpen = false

        init(context: WidgetContext, channel: WidgetChannel) {
            let (l10n, language) = (context.l10n, context.language)
            if context.kind == .live {
                let live = channel.live
                if let onAir = live?.onAir, live?.isCurrent(at: context.now) == true {
                    value = onAir.viewers.map { DisplayFormat.count($0, language) } ?? l10n("studio.live.badge")
                    detail = l10n("studio.live.stat.watching")
                } else if let next = live?.upcoming.first(where: { $0.starts > context.now }) {
                    value = DisplayFormat.date(next.starts, .dateTime.hour().minute(), language)
                    detail = DisplayFormat.shortDay(next.starts, language, now: context.now)
                } else {
                    value = DisplayFormat.number(0, language)
                    detail = l10n("widget.live.none")
                }
                return
            }
            let metric = context.kind.metric
            guard let numbers = channel.days?.numbers(context.period) else {
                (value, detail) = ("", "")
                return
            }
            value =
                metric == .subscribers
                ? DisplayFormat.count(channel.days?.subscribers ?? 0, language) : metric.text(numbers.total(metric), language)
            let change = numbers.change(metric).map { DisplayFormat.percent($0, language, signed: true) }
            // The channel has taken the place of the widget's name over the number.
            detail = DisplayFormat.meta([context.namesChannel ? context.title : nil, change, context.days], language)
            values = numbers.values(metric)
            lastIsOpen = numbers.lastIsOpen(at: context.now)
        }
    }

    /// Whose number it is, once there are several channels.
    private var channel: String? { context.flatMap { $0.namesChannel ? $0.channelName : nil } }

    @ViewBuilder private func content(_ facts: Facts) -> some View {
        switch size {
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: kind.icon).font(.system(size: 13, weight: .semibold))
                    Text(facts.value).font(.system(size: 16, weight: .bold)).monospacedDigit().minimumScaleFactor(0.5)
                        .lineLimit(1).widgetAccentable()
                    if let channel { Text(channel).font(.system(size: 9)).lineLimit(1) }
                }
                .padding(.horizontal, 5)
            }
        case .inline:
            Label(
                DisplayFormat.meta(["\(facts.value) \(l10n("widget.\(kind.name).title"))", channel], l10n.language),
                systemImage: kind.icon)
        default:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Label(channel ?? l10n("widget.\(kind.name).title"), systemImage: kind.icon).font(.caption).fontWeight(
                        .semibold
                    )
                    .widgetAccentable()
                    Text(facts.value).font(.title2).fontWeight(.bold).monospacedDigit()
                    Text(facts.detail).font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if facts.values.count > 1 {
                    WidgetChart(values: facts.values, lastIsOpen: facts.lastIsOpen).frame(maxWidth: 56, maxHeight: 40)
                }
            }
        }
    }
}
