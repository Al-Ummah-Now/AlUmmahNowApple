import AUNCoreBridge
import AUNDesign
import SwiftUI

/// On air: who is watching and for how long. Otherwise the next stream.
struct LiveWidget: View {
    @Environment(\.l10n) private var l10n
    let context: WidgetContext
    let live: WidgetLive
    let size: WidgetSize

    private var next: [WidgetLive.Upcoming] { live.upcoming.filter { $0.starts > context.now } }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            WidgetHeader(context: context, showsPeriod: false, showsChannel: size == .medium)
            if let onAir = live.onAir, live.isCurrent(at: context.now) {
                HStack(alignment: .top, spacing: 14) {
                    self.onAir(onAir)
                    list("widget.live.next", next.prefix(2))
                }
            } else if live.onAir != nil {
                message(l10n("widget.live.old"))
            } else if let first = next.first {
                upcoming(first)
            } else {
                message(l10n("widget.live.none"))
            }
            if size == .small {
                WidgetSmallFooter(context: context)
            } else {
                HStack {
                    Spacer(minLength: 0)
                    WidgetFreshness(context: context)
                }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).widgetText(.body, lines: 4).foregroundStyle(Fanous.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func onAir(_ stream: WidgetLive.OnAir) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(l10n("studio.live.badge")).widgetText(.note, weight: .bold).foregroundStyle(Fanous.onLive)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Fanous.live))
                if let started = stream.startedAt {
                    // Counts up by itself, without a new entry in the timeline.
                    Text(started, style: .timer).widgetText(.body).foregroundStyle(Fanous.textSecondary)
                }
            }
            if let viewers = stream.viewers {
                let figure = WidgetFigure(text: DisplayFormat.count(viewers, l10n.language))
                ViewThatFits(in: .horizontal) {
                    if size == .medium {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            figure; watching
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        figure; watching
                    }
                }
            }
            Spacer(minLength: 0)
            Text(stream.title).widgetText(.body, weight: .semibold, lines: size == .small ? 1 : 2)
                .foregroundStyle(Fanous.textPrimary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var watching: some View {
        Text(l10n("studio.live.stat.watching")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
    }

    private func upcoming(_ stream: WidgetLive.Upcoming) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n("widget.live.next")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                WidgetFigure(text: time(stream.starts), role: .figure)
                Text(day(stream.starts)).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.accent)
                Spacer(minLength: 0)
                Text(stream.title).widgetText(.body, lines: size == .small ? 2 : 1).foregroundStyle(Fanous.textPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            list("widget.live.after", next.dropFirst())
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The medium widget's far side: the streams still to come.
    @ViewBuilder private func list(_ heading: String, _ streams: ArraySlice<WidgetLive.Upcoming>) -> some View {
        if size == .medium, !streams.isEmpty {
            Rectangle().fill(Fanous.divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n(heading)).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                ForEach(streams, id: \.starts) { later in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(later.title).widgetText(.body).foregroundStyle(Fanous.textPrimary)
                        Text(DisplayFormat.meta([day(later.starts), time(later.starts)], l10n.language)).widgetText(.note)
                            .foregroundStyle(Fanous.textMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func time(_ date: Date) -> String { DisplayFormat.date(date, .dateTime.hour().minute(), l10n.language) }

    private func day(_ date: Date) -> String {
        DisplayFormat.gregorian.isDate(date, inSameDayAs: context.now)
            ? l10n("widget.live.today")
            : DisplayFormat.date(date, .dateTime.weekday(.abbreviated).day().month(.abbreviated), l10n.language)
    }
}

/// Where the period's views came from.
struct AudienceWidget: View {
    @Environment(\.l10n) private var l10n
    let context: WidgetContext
    let audience: WidgetAudience
    let size: WidgetSize
    @ScaledMetric(relativeTo: .body) private var nameWidth: CGFloat = 112
    @ScaledMetric(relativeTo: .body) private var shareWidth: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(context: context)
            if audience.countries.isEmpty, audience.devices.isEmpty {
                Text(l10n("studio.analytics.noVideos")).widgetText(.body).foregroundStyle(Fanous.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if size == .large {
                large
            } else {
                medium
            }
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .vertical) {
                rows(audience.countries, 4, Self.country)
                rows(audience.countries, 3, Self.country)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                if let device = audience.devices.first {
                    Text(
                        l10n(
                            "widget.audience.mostly", l10n(Self.deviceKey(device.key)),
                            DisplayFormat.percent(device.share, l10n.language))
                    )
                    .widgetText(.note).foregroundStyle(Fanous.textSecondary).layoutPriority(1)
                }
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                WidgetFigure(text: DisplayFormat.count(audience.totalViews, l10n.language))
                Text(l10n("studio.analytics.views")).widgetText(.body).foregroundStyle(Fanous.textSecondary)
            }
            section("widget.audience.countries")
            rows(audience.countries, 6, Self.country)
            WidgetDivider()
            section("widget.audience.devices")
            DeviceStrip(devices: audience.devices)
            HStack {
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private func section(_ key: String) -> some View {
        Text(l10n(key)).widgetText(.body, weight: .semibold).foregroundStyle(Fanous.textPrimary)
    }

    private func rows(
        _ rows: [AudienceStats.Row], _ count: Int, _ name: @escaping (AudienceStats.Row, L10n) -> String
    ) -> some View {
        // Columns of a fixed width around the bars: every row lines up, whatever its words.
        VStack(alignment: .leading, spacing: size == .large ? 6 : 5) {
            ForEach(rows.prefix(count)) { row in
                HStack(spacing: 10) {
                    Text(name(row, l10n)).widgetText(.body).foregroundStyle(Fanous.textPrimary)
                        .frame(width: nameWidth, alignment: .leading)
                    WidgetShareBar(share: row.share)
                    Text(DisplayFormat.percent(row.share, l10n.language)).widgetText(.body, weight: .semibold)
                        .foregroundStyle(Fanous.textPrimary).frame(width: shareWidth, alignment: .trailing)
                }
                .frame(maxHeight: size == .large ? .infinity : nil)
            }
        }
    }

    nonisolated static func country(_ row: AudienceStats.Row, _ l10n: L10n) -> String {
        row.key == AudienceStats.otherKey ? l10n("widget.audience.other") : DisplayFormat.country(row.key, l10n.language)
    }

    /// The server's device classes; anything new counts as other.
    nonisolated static func deviceKey(_ key: String) -> String {
        ["phone", "tablet", "desktop", "tv"].contains(key) ? "widget.device.\(key)" : "widget.audience.other"
    }

    nonisolated static func deviceIcon(_ key: String) -> String {
        switch key {
        case "phone": "iphone"
        case "tablet": "ipad"
        case "desktop": "desktopcomputer"
        case "tv": "tv"
        default: "ellipsis.circle"
        }
    }
}

/// Every device class beside the others, with its part of the views.
private struct DeviceStrip: View {
    @Environment(\.l10n) private var l10n
    let devices: [AudienceStats.Row]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(devices) { device in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Image(systemName: AudienceWidget.deviceIcon(device.key)).foregroundStyle(Fanous.accent)
                        Text(DisplayFormat.percent(device.share, l10n.language)).foregroundStyle(Fanous.textPrimary)
                    }
                    .widgetText(.body, weight: .semibold)
                    Text(l10n(AudienceWidget.deviceKey(device.key))).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
