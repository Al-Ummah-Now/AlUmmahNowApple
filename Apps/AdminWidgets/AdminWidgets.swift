import AUNAdminWidgets
import AUNDesign
import AUNWidgetParts
import SwiftUI
import WidgetKit

@main
struct AdminWidgets: WidgetBundle {
    var body: some Widget {
        OverviewAdminWidget()
        AttentionAdminWidget()
        HealthAdminWidget()
        LiveAdminWidget()
        JobsAdminWidget()
        // One bundle takes ten widgets at most.
        FigureAdminWidgets().body
    }
}

private struct FigureAdminWidgets: WidgetBundle {
    var body: some Widget {
        UsersAdminWidget()
        VisitsAdminWidget()
        ViewsAdminWidget()
        PlaybackAdminWidget()
        ContentAdminWidget()
        CostsAdminWidget()
        CloudAdminWidget()
        NewsletterAdminWidget()
    }
}

extension AdminWidgetKind {
    @MainActor
    fileprivate func widget() -> some WidgetConfiguration {
        described(StaticConfiguration(kind: rawValue, provider: AdminProvider(kind: self)) { AdminWidgetEntryView(entry: $0) })
    }

    @MainActor
    fileprivate func periodWidget() -> some WidgetConfiguration {
        described(
            AppIntentConfiguration(kind: rawValue, intent: AdminPeriodIntent.self, provider: AdminPeriodProvider(kind: self)) {
                AdminWidgetEntryView(entry: $0)
            })
    }

    @MainActor
    fileprivate func described(_ widget: some WidgetConfiguration) -> some WidgetConfiguration {
        let l10n = L10n(AdminWidgetStore.shared()?.read()?.language ?? .device())
        return
            widget
            .configurationDisplayName(l10n(titleKey))
            .description(l10n("\(titleKey).about"))
            .supportedFamilies(sizes.families)
    }
}

struct OverviewAdminWidget: Widget {
    var body: some WidgetConfiguration {
        AdminWidgetKind.overview.described(
            AppIntentConfiguration(
                kind: AdminWidgetKind.overview.rawValue, intent: AdminOverviewIntent.self, provider: AdminOverviewProvider()
            ) { AdminWidgetEntryView(entry: $0) })
    }
}

struct AttentionAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.attention.widget() }
}

struct HealthAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.health.widget() }
}

struct LiveAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.live.widget() }
}

struct JobsAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.jobs.widget() }
}

struct UsersAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.users.periodWidget() }
}

struct VisitsAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.visits.periodWidget() }
}

struct ViewsAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.views.periodWidget() }
}

struct PlaybackAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.playback.periodWidget() }
}

struct ContentAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.content.periodWidget() }
}

struct CostsAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.costs.widget() }
}

struct CloudAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.cloud.widget() }
}

struct NewsletterAdminWidget: Widget {
    var body: some WidgetConfiguration { AdminWidgetKind.newsletter.periodWidget() }
}
