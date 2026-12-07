import AUNCoreBridge
import AUNDesign
import Charts
import SwiftUI

/// A channel's numbers for a range, each against the period before it, with daily views and top videos.
struct AnalyticsView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let channelID: String
    private var services: StudioServices { session.services }
    @State private var period = AnalyticsPeriod.preset(.days28)
    @State private var current: ChannelStats?
    @State private var previous: ChannelStats?
    @State private var summary: AnalyticsSummary?
    @State private var phase: LoadPhase = .idle
    @State private var loadID = UUID()
    @State private var opened: VideoStats?
    @State private var metric: ChartMetric = .views
    @State private var export: CSVExport?
    @State private var message: StudioMessage?

    var body: some View {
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
                switch phase {
                case .loading where current == nil:
                    ThemeLoader().frame(maxWidth: .infinity, minHeight: 200)
                case .failed:
                    ErrorStateView { Task { await load() } }
                default:
                    if let current {
                        tiles(current)
                        // The chart beside the top videos when there is room (iPad, Mac), one under the other on iPhone.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: FanousScale.spacingLg) {
                                chart(current).frame(minWidth: 460, maxWidth: .infinity)
                                topVideos(current).frame(minWidth: 300, maxWidth: 420)
                            }
                            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                                chart(current)
                                topVideos(current)
                            }
                        }
                        if let summary { AllTimeCard(summary: summary) }
                    }
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fanousPage()
        .navigationTitle(l10n("studio.analytics.title"))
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
        guard let current else { return }
        export = CSVExport(
            file: CSVFile(AnalyticsCSV.videos(current.topVideos, header: AnalyticsCSVHeaders.videos(l10n))),
            name: "\(l10n("studio.analytics.export.videosFile"))-\(period.fileStem()).csv")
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
            current = try await now
            previous = try? await before
            return false
        }
        // Analytics is off for this channel: the tab goes away, with nothing to say.
        if loadID == id, phase == .hidden { session.featureOff(.analytics) }
    }

    /// Period numbers from the daily series, each against the period before it; lifetime totals underneath.
    private func tiles(_ stats: ChannelStats) -> some View {
        func change(_ value: (ChannelStats) -> Double) -> Double? { previous.flatMap { periodChange(value(stats), value($0)) } }
        return VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: FanousScale.spacingMd)], spacing: FanousScale.spacingMd
            ) {
                StatTile(
                    title: l10n("studio.analytics.views"), value: DisplayFormat.count(stats.periodViews, l10n.language),
                    change: change { Double($0.periodViews) })
                StatTile(
                    title: l10n("studio.analytics.watchTime"), value: ChartScale.watchTime(stats.watchTime, l10n.language),
                    change: change(\.watchTime))
                StatTile(
                    title: l10n("studio.analytics.newSubscribers"),
                    value: DisplayFormat.count(stats.periodSubscribers, l10n.language),
                    change: change { Double($0.periodSubscribers) })
            }
            Text(
                l10n(
                    "studio.analytics.lifetime", DisplayFormat.count(stats.totalViews, l10n.language),
                    DisplayFormat.count(stats.totalSubscribers, l10n.language),
                    DisplayFormat.percent(stats.engagementRate / 100, l10n.language, fraction: 0...1))
            )
            .fanousFont(.caption)
            .foregroundStyle(Fanous.textSecondary)
            .accessibilityIdentifier("analytics-lifetime")
        }
    }

    private func chart(_ stats: ChannelStats) -> some View {
        let series = ChartSeries(metric: metric, daily: stats.daily)
        return VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.daily")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FanousScale.spacingSm) {
                    ForEach(ChartMetric.allCases) { item in
                        StatusChip(title: l10n(item.titleKey), selected: metric == item) { metric = item }
                            .accessibilityIdentifier("metric-\(item.id)")
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("studio.analytics.metric"))
            .accessibilityIdentifier("analytics-metric")
            DailyChart(series: series)
            DailyTable(series: series)
        }
        .padding(FanousScale.spacingLg)
        .fanousMaterial(.card) { .rounded($0.xl) }
    }

    @ViewBuilder private func topVideos(_ stats: ChannelStats) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.topVideos")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if stats.topVideos.isEmpty {
                Text(l10n("studio.analytics.noVideos")).foregroundStyle(Fanous.textSecondary)
            }
            ForEach(stats.topVideos) { video in
                Button {
                    opened = video
                } label: {
                    HStack {
                        Text(video.displayTitle(l10n.language)).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                        Spacer()
                        Text(DisplayFormat.views(video.views, l10n))
                            .foregroundStyle(Fanous.textSecondary)
                    }
                    .fanousFont(.body)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("top-\(video.videoID)")
                Divider()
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

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(title).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            Text(value).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(FanousScale.spacingMd)
        .fanousMaterial(.card) { .rounded($0.md) }
        .accessibilityElement(children: .combine)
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
