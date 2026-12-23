import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import SwiftUI
import WidgetKit

@main
struct StudioWidgets: WidgetBundle {
    var body: some Widget {
        OverviewStudioWidget()
        ViewsStudioWidget()
        SubscribersStudioWidget()
        WatchTimeStudioWidget()
        LatestStudioWidget()
        TopVideosStudioWidget()
        LiveStudioWidget()
        AudienceStudioWidget()
    }
}

extension StudioWidgetKind {
    fileprivate var families: [WidgetFamily] {
        sizes.compactMap { size in
            switch size {
            case .small: .systemSmall
            case .medium: .systemMedium
            case .large: .systemLarge
            #if os(iOS)
                case .circular: .accessoryCircular
                case .rectangular: .accessoryRectangular
                case .inline: .accessoryInline
            #else
                case .circular, .rectangular, .inline: nil
            #endif
            }
        }
    }

    @MainActor
    fileprivate func periodWidget() -> some WidgetConfiguration {
        described(
            AppIntentConfiguration(kind: rawValue, intent: StudioWidgetIntent.self, provider: StudioPeriodProvider(kind: self)) {
                StudioWidgetEntryView(entry: $0)
            })
    }

    @MainActor
    fileprivate func channelWidget() -> some WidgetConfiguration {
        described(
            AppIntentConfiguration(
                kind: rawValue, intent: StudioChannelWidgetIntent.self, provider: StudioChannelProvider(kind: self)
            ) {
                StudioWidgetEntryView(entry: $0)
            })
    }

    @MainActor
    private func described(_ widget: some WidgetConfiguration) -> some WidgetConfiguration {
        let l10n = L10n(WidgetSnapshotStore.shared()?.read()?.language ?? .device())
        return
            widget
            .configurationDisplayName(l10n("widget.\(name).title"))
            .description(l10n("widget.\(name).about"))
            .supportedFamilies(families)
    }
}

struct OverviewStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.overview.periodWidget() }
}

struct ViewsStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.views.periodWidget() }
}

struct SubscribersStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.subscribers.periodWidget() }
}

struct WatchTimeStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.watchTime.periodWidget() }
}

struct LatestStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.latest.channelWidget() }
}

struct TopVideosStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.topVideos.periodWidget() }
}

struct LiveStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.live.channelWidget() }
}

struct AudienceStudioWidget: Widget {
    var body: some WidgetConfiguration { StudioWidgetKind.audience.periodWidget() }
}
