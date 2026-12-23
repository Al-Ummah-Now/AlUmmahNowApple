import AUNCoreBridge
import AUNDesign
import Charts
import SwiftUI

/// A channel's numbers for a range, each against the period before it, with daily views and top videos.
struct AnalyticsView: View {
    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession
    let channelID: String
    private var services: StudioServices { session.services }
    @State private var period = AnalyticsPeriod.preset(.days28)
    @State private var current: ChannelStats?
    @State private var previous: ChannelStats?
    /// The videos most watched in the period. `ChannelStats.topVideos` ranks by all-time views instead.
    @State private var top: [VideoStats] = []
    @State private var summary: AnalyticsSummary?
    @State private var phase: LoadPhase = .idle
    @State private var loadID = UUID()
    @State private var opened: VideoStats?
    @State private var metric: ChartMetric = .views
    @State private var export: CSVExport?
    @State private var message: StudioMessage?

    private static let topCount = 10

    /// Where `-AUNScrollTo` can land: the page's top (the range chips) and the daily chart.
    private static let sections = ["analytics-range", "analytics-daily"]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                        AnalyticsPeriodPicker(period: $period)
                        Spacer(minLength: FanousScale.spacingSm)
                        Menu {
                            Button(l10n("studio.analytics.export.daily")) { exportDaily() }
                                .accessibilityIdentifier("analytics-export-daily")
                            Button(l10n("studio.analytics.export.videos")) { exportVideos() }
                                .accessibilityIdentifier("analytics-export-videos")
                        } label: {
                            Label(l10n("studio.analytics.export"), systemImage: "square.and.arrow.down")
                        }
                        .fixedSize()
                        .disabled(current == nil)
                        .accessibilityIdentifier("analytics-export")
                    }
                    // The page's top edge, for a review frame that starts a few points down it
                    // (`-AUNScrollTo analytics-range+<points>`).
                    .scrollSection("analytics-range")
                    switch phase {
                    case .loading where current == nil:
                        ThemeLoader().frame(maxWidth: .infinity, minHeight: 200)
                    case .failed:
                        ErrorStateView { Task { await load() } }
                    default:
                        if let current {
                            tiles(current)
                            // The chart beside the top videos when there is room (iPad, Mac), one under the other on iPhone.
                            // ViewThatFits picks by ideal width, so each side's ideal is the width it takes once laid
                            // out: the side by side row is only chosen when both fit, never wider than the window.
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: FanousScale.spacingLg) {
                                    chart(current).frame(minWidth: 460, idealWidth: 460, maxWidth: .infinity)
                                    topVideos.frame(minWidth: 420, idealWidth: 420, maxWidth: 420)
                                }
                                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                                    chart(current)
                                    topVideos
                                }
                            }
                            // The chart's top edge in either layout.
                            .scrollSection("analytics-daily")
                        }
                        if let summary { AllTimeCard(summary: summary) }
                    }
                    ScrollTargetRoom(among: Self.sections, aliases: ["analytics-table": "analytics-daily"])
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollsToRequestedSection(
                proxy, among: Self.sections, aliases: ["analytics-table": "analytics-daily"], ready: current != nil)
        }
        .fanousPage()
        .navigationTitle(l10n("studio.analytics.title"))
        .task(id: window.linkSerial) { await openLink() }
        .task(id: period) { await load() }
        .task { summary = try? await retryingRebuild { try await services.insights.analyticsSummary(channelID: channelID) } }
        .csvExporter($export) { error in
            AUNLog.studio.error("Saving the CSV failed: \(error)")
            message = ("studio.analytics.export.failed", [])
        }
        .overlay(alignment: .bottom) { MessageBanner(message: $message) }
        .sheet(item: $opened) { video in
            NavigationStack {
                VideoDeepDiveView(services: services, video: video, period: period)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(l10n("common.dismiss")) { opened = nil } }
                    }
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(macOS)
                .frame(minWidth: 640, minHeight: 560)
            #endif
        }
    }

    private func exportDaily() {
        guard let current else { return }
        export = CSVExport(
            file: CSVFile(AnalyticsCSV.daily(current.daily, header: AnalyticsCSVHeaders.daily(l10n))),
            name: "\(l10n("studio.analytics.export.dailyFile"))-\(period.fileStem()).csv")
    }

    private func exportVideos() {
        guard current != nil else { return }
        export = CSVExport(
            file: CSVFile(AnalyticsCSV.videos(top, header: AnalyticsCSVHeaders.videos(l10n))),
            name: "\(l10n("studio.analytics.export.videosFile"))-\(period.fileStem()).csv")
    }

    /// What a widget or a link asked for: the same period, and the video's own page.
    private func openLink() async {
        guard let link = window.takeAnalytics(for: channelID) else { return }
        if let range = link.period { period = .preset(range) }
        guard let id = link.videoID else { return }
        do {
            opened = try await services.studio.videoStats(
                videoID: id, period: period.periods().current, accountID: session.account?.id)
        } catch {
            AUNLog.studio.error("Opening a video's numbers from a link failed: \(error)")
        }
    }

    /// Ends in the numbers, an error with Retry, or no Analytics at all (`feature_off`). A load replaced by a newer
    /// range leaves the phase to the newer one.
    private func load() async {
        let periods = period.periods()
        let accountID = session.account?.id
        let id = UUID()
        loadID = id
        await LoadPhase.run(from: phase, set: { if loadID == id { phase = $0 } }) {
            async let now = retryingRebuild {
                try await services.studio.channelStats(channelID: channelID, period: periods.current, accountID: accountID)
            }
            async let before = retryingRebuild {
                try await services.studio.channelStats(channelID: channelID, period: periods.previous, accountID: accountID)
            }
            async let most = retryingRebuild {
                try await services.studio.topVideos(
                    channelID: channelID, period: periods.current, limit: Self.topCount, accountID: accountID)
            }
            let stats = try await now
            // Without the ranking the page still has the channel's leading videos, with their views in the period.
            let ranked = (try? await most) ?? stats.topVideos
            guard loadID == id else { return false }
            (current, top) = (stats, ranked)
            previous = try? await before
            return false
        }
        // Analytics is off for this channel: the tab goes away, with nothing to say.
        if loadID == id, phase == .hidden { session.featureOff(.analytics) }
    }

    /// Period numbers from the daily series, each against the period before it; lifetime totals underneath.
    private func tiles(_ stats: ChannelStats) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            // One row of equal tiles where they fit (every language the same height), else one under the other, tighter, so
            // the chart and its table control stay above the iPhone tab bar in Arabic's taller type too.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: FanousScale.spacingMd) { statTiles(stats, stacked: false) }
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: FanousScale.spacingSm) { statTiles(stats, stacked: true) }
            }
            Text(
                l10n(
                    "studio.analytics.lifetime", DisplayFormat.views(stats.totalViews, l10n),
                    DisplayFormat.subscribers(stats.totalSubscribers, l10n),
                    DisplayFormat.percent(stats.engagementRate / 100, l10n.language, fraction: 0...1))
            )
            .fanousFont(.caption)
            .foregroundStyle(Fanous.textSecondary)
            .accessibilityIdentifier("analytics-lifetime")
        }
    }

    @ViewBuilder
    private func statTiles(_ stats: ChannelStats, stacked: Bool) -> some View {
        let change = { (value: (ChannelStats) -> Double) -> Double? in
            previous.flatMap { periodChange(value(stats), value($0)) }
        }
        StatTile(
            title: l10n("studio.analytics.views"), value: DisplayFormat.count(stats.periodViews, l10n.language),
            change: change { Double($0.periodViews) }, stacked: stacked)
        StatTile(
            title: l10n("studio.analytics.watchTime"), value: ChartScale.watchTime(stats.watchTime, l10n.language),
            change: change(\.watchTime), stacked: stacked)
        StatTile(
            title: l10n("studio.analytics.newSubscribers"),
            value: DisplayFormat.count(stats.periodSubscribers, l10n.language),
            change: change { Double($0.periodSubscribers) }, stacked: stacked)
    }

    private func chart(_ stats: ChannelStats) -> some View {
        let series = ChartSeries(metric: metric, daily: stats.daily)
        return VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.daily")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            FlowLayout {
                ForEach(ChartMetric.allCases) { item in
                    StatusChip(title: l10n(item.titleKey), selected: metric == item) { metric = item }
                        .accessibilityIdentifier("metric-\(item.id)")
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("studio.analytics.metric"))
            .accessibilityIdentifier("analytics-metric")
            DailyChart(series: series)
            DailyTable(series: series)
        }
        .padding(FanousScale.spacingLg)
        .fanousMaterial(.card) { .rounded($0.xl) }
    }

    private var topVideos: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.topVideos")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if top.isEmpty {
                Text(l10n("studio.analytics.noVideos")).foregroundStyle(Fanous.textSecondary)
            }
            // The range's views, as the period above counts them; dividers only between rows.
            ForEach(Array(top.enumerated()), id: \.element.id) { index, video in
                if index > 0 { Divider() }
                Button {
                    opened = video
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
                        Text(video.displayTitle(l10n.language)).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                        Spacer(minLength: 0)
                        Text(DisplayFormat.views(video.periodViews, l10n))
                            .foregroundStyle(Fanous.textSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .fanousFont(.body)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("top-\(video.videoID)")
            }
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.xl) }
    }
}

/// One number with its change against the previous period.
struct StatTile: View {
    @Environment(\.l10n) private var l10n
    let title: String
    let value: String
    let change: Double?
    /// One of a column of tiles (iPhone): less padding, so the column takes less of the screen.
    var stacked = false

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(title).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            Text(value).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).lineLimit(1).fixedSize()
            if let change {
                Text(
                    l10n(
                        "studio.analytics.change",
                        DisplayFormat.percent(change, l10n.language, signed: true))
                )
                .fanousFont(.caption)
                .foregroundStyle(change >= 0 ? Fanous.successText : Fanous.errorText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, FanousScale.spacingMd)
        .padding(.vertical, stacked ? FanousScale.spacingSm : FanousScale.spacingMd)
        // Combined inside the card: outside it, the element's frame took in the card's shadow and VoiceOver's
        // outline (and the review edge check) ran far past the card.
        .accessibilityElement(children: .combine)
        .fanousMaterial(.card) { .rounded($0.md) }
    }
}

/// A video's numbers for the last 28 days, with its daily views.
struct VideoStatsView: View {
    @Environment(\.l10n) private var l10n
    let services: StudioServices
    let videoID: String
    /// The stats API answered 404 `feature_off`; whoever shows this hides it.
    var onFeatureOff: () -> Void = {}
    @State private var stats: VideoStats?
    @State private var phase: LoadPhase = .idle

    var body: some View {
        Group {
            if phase == .ready, let stats {
                let language = l10n.language
                LabeledContent(l10n("studio.analytics.views"), value: DisplayFormat.count(stats.periodViews, language))
                LabeledContent(l10n("studio.analytics.watchTime"), value: ChartScale.watchTime(stats.watchTime, language))
                LabeledContent(
                    l10n("studio.analytics.averageView"), value: DisplayFormat.duration(stats.averageViewDuration, language))
                LabeledContent(l10n("studio.analytics.likes"), value: DisplayFormat.count(stats.periodLikes, language))
                LabeledContent(l10n("studio.analytics.comments"), value: DisplayFormat.count(stats.periodComments, language))
                if !stats.daily.isEmpty {
                    DailyChart(series: ChartSeries(metric: .views, daily: stats.daily), height: 160)
                }
            } else if phase == .failed {
                Text(l10n("common.error.load")).foregroundStyle(Fanous.errorText)
            } else if phase == .empty {
                Text(l10n("studio.analytics.empty.views")).foregroundStyle(Fanous.textSecondary)
            } else if phase == .idle || phase.isLoading {
                // Drawn before the first load too: `.task` never runs on an empty group.
                ProgressView().accessibilityLabel(l10n("common.loading"))
            }
        }
        .task {
            await LoadPhase.run(from: phase, set: { phase = $0 }) {
                stats = try await retryingRebuild {
                    try await services.studio.videoStats(videoID: videoID, period: AnalyticsRange.days28.periods().current)
                }
                return false
            }
            if phase == .hidden { onFeatureOff() }
        }
        .accessibilityIdentifier("video-stats")
    }
}

/// Analytics answers 503 `index_rebuilding` while the ownership index heals: try once more after a few seconds.
func retryingRebuild<T: Sendable>(
    after delay: Duration = .seconds(3), _ load: @Sendable () async throws -> T
) async throws -> T {
    do {
        return try await load()
    } catch CoreError.http(status: 503) {
        try await Task.sleep(for: delay)
        return try await load()
    }
}
