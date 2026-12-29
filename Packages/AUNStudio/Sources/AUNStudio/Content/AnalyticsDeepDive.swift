import AUNCoreBridge
import AUNDesign
import Charts
import SwiftUI

/// Preset periods plus "Custom", which shows a from/to pair (UTC days, at most a year).
struct AnalyticsPeriodPicker: View {
    @Environment(\.l10n) private var l10n
    @Binding var period: AnalyticsPeriod

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            // The range as chips, the selected one gold (a system segmented control can't take the gradient).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FanousScale.spacingSm) {
                    ForEach(AnalyticsRange.allCases, id: \.self) { item in
                        StatusChip(
                            title: DisplayFormat.days(item.rawValue, l10n),
                            selected: period.preset == item
                        ) { period = .preset(item) }
                        .accessibilityIdentifier("range-\(item.rawValue)")
                    }
                    StatusChip(title: l10n("studio.analytics.custom"), selected: period.preset == nil) {
                        period = AnalyticsPeriod(preset: nil, from: period.from, to: period.to)
                    }
                    .accessibilityIdentifier("range-custom")
                }
                .padding(.vertical, 2)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("studio.analytics.range"))
            .accessibilityIdentifier("analytics-range")
            if period.preset == nil {
                HStack(spacing: FanousScale.spacingMd) {
                    DatePicker(
                        l10n("studio.analytics.from"),
                        selection: Binding(get: { period.from }, set: { period.from = $0 }),
                        in: ...period.to, displayedComponents: .date
                    )
                    .accessibilityIdentifier("analytics-from")
                    DatePicker(
                        l10n("studio.analytics.to"), selection: Binding(get: { period.to }, set: { period.to = $0 }),
                        in: period.from...Date(), displayedComponents: .date
                    )
                    .accessibilityIdentifier("analytics-to")
                }
                .environment(\.locale, l10n.language.locale)
                Text(l10n("studio.analytics.customHint")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
        }
    }
}

/// Lifetime totals of the channel (`/api/analytics/summary`).
struct AllTimeCard: View {
    @Environment(\.l10n) private var l10n
    let summary: AnalyticsSummary

    var body: some View {
        let language = l10n.language
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.allTime")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: FanousScale.spacingMd)], spacing: FanousScale.spacingMd
            ) {
                StatTile(
                    title: l10n("studio.analytics.views"), value: DisplayFormat.count(summary.totalViews, language), change: nil)
                StatTile(
                    title: l10n("studio.analytics.subscribers"),
                    value: DisplayFormat.count(summary.totalSubscribers, language), change: nil)
                StatTile(
                    title: l10n("studio.analytics.videos"), value: DisplayFormat.count(summary.totalVideos, language),
                    change: nil)
                StatTile(
                    title: l10n("studio.analytics.likes"), value: DisplayFormat.count(summary.totalLikes, language), change: nil)
                StatTile(
                    title: l10n("studio.analytics.comments"), value: DisplayFormat.count(summary.totalComments, language),
                    change: nil)
                StatTile(
                    title: l10n("studio.analytics.averagePerVideo"),
                    value: DisplayFormat.count(Int(summary.averageViewsPerVideo.rounded()), language), change: nil)
                StatTile(
                    title: l10n("studio.analytics.engagement"),
                    value: DisplayFormat.percent(summary.engagementRate / 100, language, fraction: 0...1),
                    change: nil)
            }
        }
        .padding(FanousScale.spacingLg)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityIdentifier("analytics-all-time")
    }
}

/// One video over the chosen period: its numbers, views per day and how long viewers keep watching, with CSV export.
struct VideoDeepDiveView: View {
    @Environment(\.l10n) private var l10n
    let services: StudioServices
    let video: VideoStats
    /// Reads a joined video's numbers, which its own channel shares. The page then has the period's choice itself.
    private let shared: (@MainActor (DateInterval) async throws -> SharedVideoAnalytics)?
    @State private var period: AnalyticsPeriod
    @State private var stats: VideoStats?
    @State private var retention: RetentionCurve?
    @State private var failed = false
    @State private var export: CSVExport?
    @State private var message: StudioMessage?

    init(
        services: StudioServices, video: VideoStats, period: AnalyticsPeriod,
        shared: (@MainActor (DateInterval) async throws -> SharedVideoAnalytics)? = nil
    ) {
        self.services = services
        self.video = video
        self.shared = shared
        _period = State(initialValue: period)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                if shared != nil { AnalyticsPeriodPicker(period: $period) }
                if let stats {
                    HStack {
                        Spacer()
                        Menu {
                            Button(l10n("studio.analytics.export.daily")) { exportDaily() }
                            Button(l10n("studio.analytics.export.retention")) { exportRetention() }
                                .disabled(retention?.points == nil)
                        } label: {
                            Label(l10n("studio.analytics.export"), systemImage: "square.and.arrow.down")
                        }
                        .fixedSize()
                        .accessibilityIdentifier("video-export")
                    }
                    numbers(stats)
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        Text(l10n("studio.analytics.daily")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        let series = ChartSeries(metric: .views, daily: stats.daily)
                        DailyChart(series: series, height: 180)
                        DailyTable(series: series)
                    }
                    .padding(FanousScale.spacingLg)
                    .fanousMaterial(.card) { .rounded($0.lg) }
                    retentionCard
                } else if failed {
                    ErrorStateView { Task { await load() } }
                } else {
                    ThemeLoader().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(FanousScale.spacingLg)
        }
        .fanousPage()
        .navigationTitle(video.displayTitle(l10n.language))
        .task(id: period) { await load() }
        .csvExporter($export) { error in
            AUNLog.studio.error("Saving the CSV failed: \(error)")
            message = ("studio.analytics.export.failed", [])
        }
        .overlay(alignment: .bottom) { MessageBanner(message: $message) }
        .accessibilityIdentifier("video-deep-dive")
    }

    private func load() async {
        let current = period.periods().current
        do {
            if let shared {
                let answer = try await retryingRebuild { try await shared(current) }
                try Task.checkCancellation()
                (stats, retention, failed) = (answer.stats, answer.retention, false)
                return
            }
            async let numbers = retryingRebuild { try await services.studio.videoStats(videoID: video.videoID, period: current) }
            async let curve = retryingRebuild { try await services.insights.retention(videoID: video.videoID, period: current) }
            stats = try await numbers
            retention = try? await curve
            failed = false
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            AUNLog.studio.error("Video analytics failed: \(error)")
            // Another period's numbers are not left under the one just chosen
            if shared != nil { stats = nil }
            failed = stats == nil
        }
    }

    private func numbers(_ stats: VideoStats) -> some View {
        let language = l10n.language
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 140), spacing: FanousScale.spacingMd)], spacing: FanousScale.spacingMd
        ) {
            StatTile(title: l10n("studio.analytics.views"), value: DisplayFormat.count(stats.periodViews, language), change: nil)
            StatTile(
                title: l10n("studio.analytics.watchTime"), value: ChartScale.watchTime(stats.watchTime, language), change: nil)
            StatTile(
                title: l10n("studio.analytics.averageView"),
                value: DisplayFormat.duration(stats.averageViewDuration, language), change: nil)
            StatTile(title: l10n("studio.analytics.likes"), value: DisplayFormat.count(stats.periodLikes, language), change: nil)
            StatTile(
                title: l10n("studio.analytics.comments"), value: DisplayFormat.count(stats.periodComments, language),
                change: nil)
        }
    }

    private var retentionCard: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.analytics.retention")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let retention, let points = retention.points, !points.isEmpty {
                Text(
                    DisplayFormat.counted(retention.starts, "studio.analytics.retentionStarts", l10n)
                )
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                RetentionChart(points: points)
            } else {
                Text(l10n("studio.analytics.retentionTooFew")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
        }
        .padding(FanousScale.spacingLg)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityIdentifier("video-retention")
    }

    private var stem: String { "\(video.videoID)-\(period.fileStem())" }

    private func exportDaily() {
        guard let stats else { return }
        export = CSVExport(
            file: CSVFile(AnalyticsCSV.daily(stats.daily, header: AnalyticsCSVHeaders.daily(l10n))),
            name: "\(l10n("studio.analytics.export.dailyFile"))-\(stem).csv")
    }

    private func exportRetention() {
        guard let retention else { return }
        export = CSVExport(
            file: CSVFile(AnalyticsCSV.retention(retention, header: AnalyticsCSVHeaders.retention(l10n))),
            name: "\(l10n("studio.analytics.export.retentionFile"))-\(stem).csv")
    }
}

/// Share of viewers still watching across the video, 0–100 % of its length.
/// In Arabic the value axis is on the right and time runs from right to left, matching `DailyChart`.
struct RetentionChart: View {
    @Environment(\.l10n) private var l10n
    let points: [RetentionCurve.Point]

    private var rtl: Bool { l10n.language.isRTL }

    static func plotPosition(for bucket: Double, rtl: Bool) -> Double {
        rtl ? 100 - bucket : bucket
    }

    static func bucket(atPlotPosition position: Double, rtl: Bool) -> Double {
        rtl ? 100 - position : position
    }

    var body: some View {
        let language = l10n.language
        let ordered = rtl ? points.sorted { $0.bucket > $1.bucket } : points.sorted { $0.bucket < $1.bucket }
        Chart(ordered) { point in
            let x = Self.plotPosition(for: point.bucket, rtl: rtl)
            AreaMark(
                x: .value(l10n("studio.analytics.csv.position"), x),
                y: .value(l10n("studio.analytics.csv.watching"), point.share)
            )
            .foregroundStyle(Fanous.accent.opacity(0.18))
            LineMark(
                x: .value(l10n("studio.analytics.csv.position"), x),
                y: .value(l10n("studio.analytics.csv.watching"), point.share)
            )
            .foregroundStyle(Fanous.accent)
            .lineStyle(StrokeStyle(lineWidth: 2))
        }
        .chartXScale(domain: 0...100)
        .chartYScale(domain: 0...1)
        .chartXAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine().foregroundStyle(Fanous.outline)
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        let bucket = Self.bucket(atPlotPosition: position, rtl: rtl)
                        Text(DisplayFormat.percent(bucket / 100, language)).foregroundStyle(Fanous.textSecondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: rtl ? .trailing : .leading, values: [0, 0.5, 1]) { value in
                AxisGridLine().foregroundStyle(Fanous.outline)
                AxisValueLabel {
                    if let share = value.as(Double.self) {
                        Text(DisplayFormat.percent(share, language)).foregroundStyle(Fanous.textSecondary)
                    }
                }
            }
        }
        .frame(height: 200)
        // The plot is laid out left to right on purpose; positions and the axis side carry the direction.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(l10n("studio.analytics.retention"))
        .accessibilityValue(summary)
    }

    /// The audio-graph-free summary: where half the viewers had left, and how many watched to the end.
    private var summary: String {
        let language = l10n.language
        let end = points.last?.share ?? 0
        let half = points.first { $0.share < 0.5 }?.bucket
        let endText = DisplayFormat.percent(end, language)
        guard let half else { return l10n("studio.analytics.retentionSummaryEnd", endText) }
        return l10n("studio.analytics.retentionSummary", DisplayFormat.percent(half / 100, language), endText)
    }
}
