import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// Costs and analytics in detail: one kind of figures at a time, for 7, 30 or 90 days.
struct FiguresPage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    var body: some View {
        BoardPage {
            FetchedContent(source: model.figures, retry: { await model.loadFigures() }, content: page)
        }
        .refreshable { await model.loadFigures() }
        .task(id: model.figureAsked) { await model.loadFigures() }
        .safeAreaInset(edge: .top, spacing: 0) { filter }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-figures")
    }

    @ViewBuilder private func page(_ figures: AdminFigures) -> some View {
        switch model.figure {
        case .costs: PartContent(part: figures.costs) { costs in CostCards(costs: costs) }
        case .visits:
            PartContent(part: figures.visits) { visits in
                trend(visits.visits, "visits")
                shares("admin.visits.sources", "arrow.down.forward.circle", visits.sources, "admin.source")
                shares("admin.visits.landing", "doc.text", visits.landing, "admin.landing")
                shares("admin.visits.devices", "iphone", visits.devices, "admin.device")
            }
        case .views:
            PartContent(part: figures.views) { views in
                trend(views.views, "views")
                top(views.top)
            }
        case .users:
            PartContent(part: figures.users) { users in
                trend(users.joined, "users", style: .bars)
                facts([
                    ("admin.users.total", DisplayFormat.number(users.total, l10n.language), false),
                    ("admin.users.creators", number(users.creators), false),
                    (
                        "admin.users.withoutTier", number(users.withoutTier), (users.withoutTier ?? 0) > 0
                    ),
                ])
            }
        case .playback:
            PartContent(part: figures.playback) { playback in
                trend(playback.plays, "playback")
                quality(playback)
                trend(playback.errors, "errors", style: .bars, moreIsWorse: true)
            }
        case .content:
            PartContent(part: figures.content) { content in
                trend(content.added, "content", style: .bars)
                facts(
                    [
                        ("admin.content.videos", DisplayFormat.number(content.videos, l10n.language), false),
                        ("admin.content.shorts", DisplayFormat.number(content.shorts, l10n.language), false),
                        ("admin.content.channels", DisplayFormat.number(content.channels, l10n.language), false),
                    ]
                        + (content.storageBytes.map {
                            [("admin.content.storage", DisplayFormat.fileSize($0, l10n.language), false)]
                        } ?? []))
            }
        case .newsletter:
            PartContent(part: figures.newsletter) { letter in
                trend(letter.joined, "newsletter", style: .bars)
                facts([
                    ("admin.newsletter.total", DisplayFormat.number(letter.total, l10n.language), false),
                    ("admin.newsletter.english", DisplayFormat.number(letter.english, l10n.language), false),
                    ("admin.newsletter.arabic", DisplayFormat.number(letter.arabic, l10n.language), false),
                    (
                        "admin.newsletter.sent",
                        letter.lastSentAt.map { Figures.ago($0, figures.asOf, l10n.language) } ?? l10n("admin.never"), false
                    ),
                ])
            }
        }
    }

    private var filter: some View {
        ChoiceChips(
            choices: model.access.figures.map {
                .init(value: $0, title: l10n($0.titleKey), icon: $0.icon, identifier: "figure-\($0.rawValue)")
            }, selection: $model.figure
        )
        .background { FanousSurfaceKind(kind: .page, shape: .rect) }
    }

    private func number(_ value: Int?) -> String {
        value.map { DisplayFormat.number($0, l10n.language) } ?? l10n("admin.state.unknown")
    }

    private var periodNote: String { l10n("widget.period", DisplayFormat.days(model.period, l10n)) }

    private func trend(
        _ days: AdminDays, _ name: String, style: WidgetChart.Style = .area, moreIsWorse: Bool = false
    ) -> some View {
        TrendCard(days: days, name: name, style: style, moreIsWorse: moreIsWorse, period: $model.period)
    }

    private func shares(_ title: String, _ icon: String, _ shares: [AdminShare], _ names: String) -> some View {
        BoardCard(title: l10n(title), icon: icon, note: periodNote) {
            ShareRows(shares: shares, names: names)
        }
    }

    private func facts(_ facts: [(String, String, Bool)]) -> some View {
        BoardCard(title: l10n("admin.facts.now"), icon: "number") {
            VStack(spacing: FanousScale.spacingSm) {
                ForEach(facts, id: \.0) { FactLine(name: l10n($0.0), value: $0.1, isAlert: $0.2) }
            }
        }
    }

    private func top(_ videos: [AdminTopVideo]) -> some View {
        BoardCard(title: l10n("admin.views.top"), icon: "trophy", note: periodNote) {
            DividedRows(items: videos) { video in
                BoardRow(title: video.title) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(DisplayFormat.count(video.views, l10n.language)).fanousFont(.label).fontWeight(.semibold)
                            .monospacedDigit().foregroundStyle(Fanous.textPrimary)
                        if let change = video.change {
                            ChangeMark(change: change)
                        } else {
                            Text(l10n("admin.new")).fanousFont(.caption).foregroundStyle(Fanous.accent)
                        }
                    }
                }
            }
        }
    }

    private func quality(_ playback: AdminPlaybackFigures) -> some View {
        BoardCard(
            title: l10n("admin.playback.quality"), icon: "speedometer", note: periodNote
        ) {
            VStack(spacing: FanousScale.spacingSm) {
                FactLine(
                    name: l10n("admin.playback.watched"), value: ChartScale.watchTime(playback.watchSeconds, l10n.language))
                FactLine(name: l10n("admin.playback.start"), value: seconds(playback.startSeconds))
                FactLine(name: l10n("admin.playback.startBefore"), value: seconds(playback.startSecondsBefore))
                FactLine(
                    name: l10n("admin.playback.buffering"),
                    value: playback.buffering.map { SiteCard.uptime($0, l10n.language) } ?? l10n("admin.state.unknown"))
                FactLine(
                    name: l10n("admin.playback.neverStarted"), value: DisplayFormat.number(playback.neverStarted, l10n.language))
            }
        }
    }

    private func seconds(_ value: Double?) -> String {
        value.map { l10n("admin.seconds", DisplayFormat.number($0, l10n.language, fraction: 1...1)) }
            ?? l10n("admin.state.unknown")
    }
}

/// A period's total, how it compares, and its days beside those before.
private struct TrendCard: View {
    @Environment(\.l10n) private var l10n
    let days: AdminDays
    let name: String
    let style: WidgetChart.Style
    let moreIsWorse: Bool
    @Binding var period: Int

    var body: some View {
        let shown = days.last(period)
        let before = Array(days.counts.dropLast(period).suffix(period))
        let hasBefore = style == .area && before.count == period
        BoardCard(title: l10n("admin.trend.\(name)"), icon: "chart.xyaxis.line") {
            Picker(l10n("admin.period"), selection: $period) {
                ForEach(AdminPeriod.all, id: \.self) { Text(DisplayFormat.days($0, l10n)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Text(DisplayFormat.count(Int(shown.total), l10n.language)).fanousFont(.display).monospacedDigit()
                    .foregroundStyle(Fanous.textPrimary)
                ChangeMark(change: days.change(period), moreIsWorse: moreIsWorse)
                Spacer(minLength: 0)
                Text(l10n("widget.today", DisplayFormat.count(Int(days.today), l10n.language))).fanousFont(.label)
                    .foregroundStyle(Fanous.textSecondary)
            }
            DayChart(
                days: shown, previous: hasBefore ? before : nil,
                style: style, label: l10n("admin.trend.\(name)"))
            if hasBefore {
                Text(l10n("admin.trend.before")).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
            }
        }
    }
}

private struct CostCards: View {
    @Environment(\.l10n) private var l10n
    let costs: AdminCostFigures

    var body: some View {
        CostCard(costs: costs)
        BoardCard(title: l10n("admin.costs.days"), icon: "calendar") {
            DayChart(days: costs.days, style: .bars, label: l10n("admin.costs.days")) { Figures.money($0, $1) }
        }
        BoardCard(title: l10n("admin.costs.vendors"), icon: "building.2", note: l10n("admin.costs.month")) {
            ShareRows(shares: costs.vendors, names: "admin.vendor", money: true)
        }
        if !costs.meters.isEmpty { meters }
        Text(l10n("admin.costs.estimate")).fanousFont(.caption).foregroundStyle(Fanous.textMuted)
    }

    private var meters: some View {
        BoardCard(title: l10n("admin.costs.meters"), icon: "gauge.with.dots.needle.50percent", note: l10n("admin.costs.month")) {
            VStack(spacing: FanousScale.spacingMd) {
                ForEach(costs.meters.sorted { $0.used / $0.included > $1.used / $1.included }) { meter in
                    VStack(spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(l10n.name("admin.meter", meter.id)).foregroundStyle(Fanous.textPrimary)
                            Spacer()
                            Text(
                                l10n(
                                    "admin.meter.of", DisplayFormat.compact(meter.used, l10n.language),
                                    DisplayFormat.compact(meter.included, l10n.language))
                            )
                            .monospacedDigit().foregroundStyle(Fanous.textSecondary)
                        }
                        .fanousFont(.label)
                        MeterBar(share: meter.used / meter.included)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
