import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// The newest public video and how it does next to the channel's average.
struct LatestWidget: View {
    @Environment(\.l10n) private var l10n
    let context: WidgetContext
    let video: WidgetVideo
    let size: WidgetSize

    private var average: Int? { context.channel.days?.averageViews }
    private var art: URL? { video.art.flatMap(context.art) }

    var body: some View {
        WidgetFit(steps: size == .large ? 1 : 2, always: true) { step in
            if size == .large { large(step) } else { medium(step) }
        }
    }

    private var published: String? {
        video.published.map { l10n("widget.published", DisplayFormat.shortDay($0, l10n.language, now: context.now)) }
    }

    private func medium(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(context: context, showsPeriod: false)
            HStack(spacing: 12) {
                WidgetArt(url: art).aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: 144)
                    // The words beside it say how high the row has to be.
                    .frame(idealHeight: 40, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    title(lines: 2)
                    if step == 0, let published { Text(published).widgetText(.note).foregroundStyle(Fanous.textMuted) }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        WidgetFigure(text: DisplayFormat.count(video.views, l10n.language), role: .value).layoutPriority(1)
                        Text(l10n("studio.analytics.views")).widgetText(.note).foregroundStyle(Fanous.textSecondary)
                    }
                    if step < 2 { counts }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                if let average {
                    Text(l10n("widget.usual", DisplayFormat.views(average, l10n))).widgetText(.note)
                        .foregroundStyle(Fanous.textSecondary).layoutPriority(1)
                }
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private func title(lines: Int) -> some View {
        Text(video.displayTitle(l10n.language))
            .widgetText(size == .large ? .title : .body, weight: .semibold, lines: lines).foregroundStyle(Fanous.textPrimary)
    }

    private var counts: some View {
        HStack(spacing: 10) {
            count("hand.thumbsup.fill", video.likes)
            count("text.bubble.fill", video.comments)
        }
    }

    private func count(_ icon: String, _ value: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).foregroundStyle(Fanous.accent)
            Text(DisplayFormat.count(value, l10n.language)).foregroundStyle(Fanous.textSecondary)
        }
        .widgetText(.note)
    }

    private func large(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetHeader(context: context, showsPeriod: false)
            WidgetArt(url: art, radius: 12).frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
            title(lines: 2)
            HStack(alignment: .top, spacing: 12) {
                WidgetStat(label: l10n("studio.analytics.views"), value: DisplayFormat.count(video.views, l10n.language))
                WidgetStat(label: l10n("studio.analytics.likes"), value: DisplayFormat.count(video.likes, l10n.language))
                WidgetStat(label: l10n("studio.analytics.comments"), value: DisplayFormat.count(video.comments, l10n.language))
            }
            if step == 0, let average {
                WidgetDivider()
                let top = Double(max(1, average, video.views))
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    bar(l10n("widget.thisVideo"), video.views, top)
                    bar(l10n("widget.average.video"), average, top)
                }
            }
            HStack {
                if let published { Text(published).widgetText(.note).foregroundStyle(Fanous.textMuted) }
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private func bar(_ label: String, _ views: Int, _ top: Double) -> some View {
        GridRow {
            Text(label).widgetText(.note).foregroundStyle(Fanous.textSecondary)
            WidgetShareBar(share: Double(views) / top)
            Text(DisplayFormat.count(views, l10n.language)).widgetText(.note, weight: .semibold)
                .foregroundStyle(Fanous.textPrimary).gridColumnAlignment(.trailing)
        }
    }
}

/// The most watched videos of the period. Each row opens its own video's numbers.
struct TopVideosWidget: View {
    let context: WidgetContext
    let videos: [WidgetVideo]
    let size: WidgetSize

    var body: some View {
        WidgetFit(steps: size == .large ? 2 : 1) { step in
            TopVideosList(context: context, videos: videos, size: size, step: step)
        }
    }
}

private struct TopVideosList: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.hasWidgetLinks) private var hasLinks
    @Environment(\.widgetTextScale) private var scale
    let context: WidgetContext
    let videos: [WidgetVideo]
    let size: WidgetSize
    let step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetHeader(context: context)
            if videos.isEmpty {
                Text(l10n("studio.analytics.noVideos")).widgetText(.body).foregroundStyle(Fanous.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if scale > 1 {
                rows((size == .large ? 5 : 3) - step, art: size == .large ? 44 : 27).frame(maxHeight: .infinity)
            } else {
                ViewThatFits(in: .vertical) {
                    if size == .large {
                        rows(5, art: 44)
                        rows(4, art: 44)
                    } else {
                        rows(3, art: 27)
                        rows(3, art: 20)
                    }
                    rows(2, art: 27)
                }
                .frame(maxHeight: .infinity)
            }
            HStack {
                Spacer(minLength: 0)
                WidgetFreshness(context: context)
            }
        }
    }

    private func rows(_ count: Int, art: CGFloat) -> some View {
        VStack(spacing: size == .large ? 7 : 4) {
            ForEach(Array(videos.prefix(count).enumerated()), id: \.element.id) { index, video in
                Group {
                    if hasLinks, let link = context.videoLink(video.id) {
                        Link(destination: link) { row(index + 1, video, art) }
                    } else {
                        row(index + 1, video, art)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            ForEach(videos.count..<max(count, videos.count), id: \.self) { _ in Color.clear }
        }
    }

    private func row(_ rank: Int, _ video: WidgetVideo, _ height: CGFloat) -> some View {
        let large = size == .large
        let top = Double(max(1, videos.first?.views ?? 1))
        return HStack(spacing: 8) {
            Text(DisplayFormat.number(rank, l10n.language)).widgetText(.body, weight: .bold).foregroundStyle(Fanous.accent)
                .frame(width: 12 * max(1, scale))
            WidgetArt(url: video.art.flatMap(context.art), radius: 5)
                .frame(width: height * 16 / 9, height: height)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // Two lines where there is room: titles that shrink to one line each get a size of their own.
                    Text(video.displayTitle(l10n.language)).widgetText(.body, lines: large || scale > 1 ? 2 : 1)
                        .foregroundStyle(Fanous.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                    Text(DisplayFormat.count(video.views, l10n.language)).widgetText(.body, weight: .semibold)
                        .foregroundStyle(Fanous.textPrimary).layoutPriority(1)
                }
                if large { WidgetShareBar(share: Double(video.views) / top) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            DisplayFormat.meta(
                [
                    DisplayFormat.number(rank, l10n.language), video.displayTitle(l10n.language),
                    DisplayFormat.views(video.views, l10n),
                ],
                l10n.language))
    }
}
