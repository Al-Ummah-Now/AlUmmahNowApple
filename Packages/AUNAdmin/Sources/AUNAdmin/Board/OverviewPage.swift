import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import SwiftUI

/// The first page: what needs a person, whether the site works, and today's figures. Every tile opens what it counts.
struct OverviewPage: View {
    let model: BoardModel

    var body: some View {
        FiguresContent(model: model) { figures in
            ForEach(model.overviewCards, id: \.self) { card($0, figures) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-overview")
    }

    @ViewBuilder private func card(_ card: OverviewCard, _ figures: AdminFigures) -> some View {
        switch card {
        case .needs: NeedsYouCard(model: model, asOf: figures.asOf, isKnown: figures.waiting.value != nil)
        case .site:
            if let site = figures.site.value { SiteCard(site: site, isShort: model.isAlarm(card)) { model.open(.site) } }
        case .costs:
            if let costs = figures.costs.value {
                CostCard(costs: costs, isShort: model.isAlarm(card)) { model.open(.figure(.costs)) }
            }
        case .today: TodayTiles(figures: figures, model: model)
        case .live: if let live = figures.live.value { LiveCard(live: live, asOf: figures.asOf) { model.open(.live) } }
        case .jobs: if let jobs = figures.jobs.value { JobsCard(jobs: jobs) { model.open(.jobs) } }
        }
    }
}

/// The figures' pages: read when they open and once a minute while they are open, and again by pulling down.
struct FiguresContent<Content: View>: View {
    let model: BoardModel
    @ViewBuilder let content: (AdminFigures) -> Content

    var body: some View {
        BoardPage {
            FetchedContent(source: model.overview, retry: { await model.loadOverview() }, content: content)
        }
        .refreshable { await model.loadOverview() }
        .task {
            while !Task.isCancelled {
                await model.loadOverview(ifOlderThan: 50)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

/// Everything that waits for a person, the overdue first; a row opens its own queue.
private struct NeedsYouCard: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel
    let asOf: Date
    /// False when the server could not count: that is not "nothing waits".
    let isKnown: Bool

    var body: some View {
        let rows = model.waiting
        if !isKnown {
            NothingCard(
                icon: "bell.badge", title: l10n("admin.state.unavailable"), message: l10n("admin.state.unavailable.message"))
        } else if rows.isEmpty {
            NothingCard(icon: "checkmark.seal", title: l10n("admin.needs.none"), message: l10n("admin.needs.none.message"))
        } else {
            BoardCard(title: l10n("admin.needs.title"), icon: "bell.badge", note: updated) {
                DividedRows(items: rows) { row in
                    BoardRow(
                        icon: row.kind.icon, title: l10n(row.kind.titleKey), detail: detail(row), isAlert: row.overdue > 0,
                        action: { model.open(row.kind.page) }
                    ) {
                        CountPill(count: row.count, hasMore: row.hasMore, isAlert: row.overdue > 0)
                    }
                    .accessibilityIdentifier("needs-\(row.kind.rawValue)")
                }
            }
        }
    }

    private var updated: String { l10n("widget.updated", Figures.time(asOf, l10n.language)) }

    private func detail(_ row: AdminWaiting) -> String? {
        let oldest = row.oldest.map { l10n("admin.needs.oldest", Figures.ago($0, asOf, l10n.language)) }
        let late = row.overdue > 0 ? DisplayFormat.counted(row.overdue, "admin.needs.late", l10n) : nil
        return DisplayFormat.meta([late, oldest], l10n.language)
    }
}

/// Whether every part of the site works, and the last 90 days.
struct SiteCard: View {
    @Environment(\.l10n) private var l10n
    let site: AdminSiteFigures
    /// Without the days: above what needs a person, which must stay in sight.
    var isShort = false
    var action: (() -> Void)?

    var body: some View {
        let troubled = site.parts.filter { $0.health != .operational }
        BoardCard(title: l10n("admin.site.title"), icon: "waveform.path.ecg", identifier: "tile-site", action: action) {
            HStack(spacing: FanousScale.spacingMd) {
                Image(systemName: troubled.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(troubled.isEmpty ? AnyShapeStyle(Fanous.successText) : AnyShapeStyle(Fanous.errorText))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(troubled.isEmpty ? l10n("admin.site.allWork") : DisplayFormat.meta(troubled.map(\.name), l10n.language))
                        .fanousFont(.title).foregroundStyle(Fanous.textPrimary).lineLimit(2)
                    Text(
                        l10n(
                            "admin.site.working", DisplayFormat.number(site.working, l10n.language),
                            DisplayFormat.number(site.parts.count, l10n.language))
                    )
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
                .multilineTextAlignment(.leading)
            }
            if !isShort {
                UptimeBars(days: site.days)
                if let uptime = site.uptime {
                    Text(l10n("admin.site.uptime", Self.uptime(uptime, l10n.language))).fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                }
            }
        }
    }

    static func uptime(_ share: Double, _ language: AppLanguage) -> String {
        DisplayFormat.format(share, FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0...2)), language)
    }
}

/// Dollars this month against the budget, with where the month is heading.
struct CostCard: View {
    @Environment(\.l10n) private var l10n
    let costs: AdminCostFigures
    /// Without the days, as `SiteCard`.
    var isShort = false
    var action: (() -> Void)?

    var body: some View {
        BoardCard(title: l10n("admin.costs.title"), icon: "creditcard", identifier: "tile-costs", action: action) {
            // Side by side where both fit whole, else one under the other.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    amount(costs.monthToDate, "admin.costs.month", .headline, .leading)
                    Spacer(minLength: FanousScale.spacingMd)
                    amount(costs.days.today, "admin.today", .title, .trailing)
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    amount(costs.monthToDate, "admin.costs.month", .headline, .leading)
                    amount(costs.days.today, "admin.today", .title, .leading)
                }
            }
            if let budget = costs.budget { MeterBar(share: costs.monthToDate / budget, mark: costs.projected / budget) }
            Text(heading).fanousFont(.label)
                .foregroundStyle(costs.isOver ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textSecondary))
                .multilineTextAlignment(.leading)
            if !isShort { WidgetChart(values: costs.days.counts, style: .bars).frame(height: 54) }
        }
    }

    private var heading: String {
        let projected = Figures.money(costs.projected, l10n.language)
        guard let budget = costs.budget else { return l10n("admin.costs.noBudget", projected) }
        return l10n(costs.isOver ? "admin.costs.over" : "admin.costs.within", projected, Figures.money(budget, l10n.language))
    }

    private func amount(
        _ dollars: Double, _ caption: String, _ role: FanousTextRole, _ alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(Figures.money(dollars, l10n.language)).fanousFont(role).monospacedDigit()
                .foregroundStyle(Fanous.textPrimary).lineLimit(1).fixedSize()
            Text(l10n(caption)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
    }
}

/// Today's visits, views and new people, each with its last two weeks and how the month compares.
private struct TodayTiles: View {
    let figures: AdminFigures
    let model: BoardModel

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            if let visits = figures.visits.value { TrendTile(figure: .visits, days: visits.visits, model: model) }
            if let views = figures.views.value { TrendTile(figure: .views, days: views.views, model: model) }
            if let users = figures.users.value { TrendTile(figure: .users, days: users.joined, model: model) }
        }
    }
}

private struct TrendTile: View {
    @Environment(\.l10n) private var l10n
    let figure: AdminFigure
    let days: AdminDays
    let model: BoardModel

    var body: some View {
        if model.access.figures.contains(figure) {
            BoardCard(
                title: l10n("admin.today.\(figure.rawValue)"), icon: figure.icon, identifier: "tile-\(figure.rawValue)",
                action: { model.open(.figure(figure)) }
            ) {
                HStack(alignment: .bottom, spacing: FanousScale.spacingLg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(DisplayFormat.count(Int(days.today), l10n.language)).fanousFont(.headline).monospacedDigit()
                            .foregroundStyle(Fanous.textPrimary)
                        HStack(spacing: 6) {
                            Text(l10n("admin.month.total", DisplayFormat.count(Int(days.last(30).total), l10n.language)))
                                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            ChangeMark(change: days.change(30))
                        }
                    }
                    .fixedSize()
                    WidgetChart(values: days.last(14).counts).frame(height: 52)
                }
            }
        }
    }
}

private struct LiveCard: View {
    @Environment(\.l10n) private var l10n
    let live: AdminLiveFigures
    let asOf: Date
    let action: () -> Void

    var body: some View {
        BoardCard(title: l10n("admin.live.title"), icon: "dot.radiowaves.left.and.right", identifier: "tile-live", action: action)
        {
            if live.onAir.isEmpty {
                Text(l10n("admin.live.none")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                    Text(DisplayFormat.count(live.watching, l10n.language)).fanousFont(.headline).monospacedDigit()
                        .foregroundStyle(Fanous.textPrimary)
                    Text(DisplayFormat.counted(live.total, "admin.live.watching", l10n)).fanousFont(.label)
                        .foregroundStyle(Fanous.textSecondary)
                }
                DividedRows(items: live.onAir) { stream in StreamRow(stream: stream, asOf: asOf) }
            }
        }
    }
}

struct StreamRow: View {
    @Environment(\.l10n) private var l10n
    let stream: AdminStream
    let asOf: Date

    var body: some View {
        BoardRow(title: stream.title ?? l10n("admin.live.private"), detail: detail) {
            if stream.endedAt == nil, stream.startedAt < asOf, let viewers = stream.viewers {
                Text(DisplayFormat.count(viewers, l10n.language)).fanousFont(.label).fontWeight(.semibold)
                    .monospacedDigit().foregroundStyle(Fanous.textPrimary)
            }
        }
    }

    private var detail: String {
        if let end = stream.endedAt {
            return DisplayFormat.meta(
                [
                    Figures.ago(end, asOf, l10n.language),
                    l10n("admin.live.peak", DisplayFormat.count(stream.peak, l10n.language)),
                ], l10n.language)
        }
        if stream.startedAt > asOf { return Figures.moment(stream.startedAt, asOf, l10n.language) }
        return DisplayFormat.meta(
            [
                l10n("admin.live.for", Figures.span(asOf.timeIntervalSince(stream.startedAt), l10n)),
                l10n("admin.live.peak", DisplayFormat.count(stream.peak, l10n.language)),
            ], l10n.language)
    }
}

/// Work on the server: what runs, what waits, what failed, and the last day by the hour.
struct JobsCard: View {
    @Environment(\.l10n) private var l10n
    let jobs: AdminJobFigures
    var action: (() -> Void)?

    var body: some View {
        BoardCard(
            title: l10n("admin.jobs.title"), icon: "gearshape.arrow.triangle.2.circlepath", identifier: "tile-jobs",
            action: action
        ) {
            HStack(alignment: .top) {
                stat("failed", jobs.failed, alert: jobs.failed > 0)
                stat("running", jobs.running)
                stat("queued", jobs.queued)
                stat("waiting", jobs.waiting)
            }
            WidgetChart(values: jobs.done, style: .bars).frame(height: 44)
            Text(
                l10n(
                    "admin.jobs.day", DisplayFormat.count(Int(jobs.done.reduce(0, +)), l10n.language),
                    DisplayFormat.count(Int(jobs.failedByHour.reduce(0, +)), l10n.language))
            )
            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary).multilineTextAlignment(.leading)
        }
    }

    private func stat(_ name: String, _ count: Int, alert: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(DisplayFormat.count(count, l10n.language)).fanousFont(.title).monospacedDigit()
                .foregroundStyle(alert ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textPrimary))
            Text(l10n("admin.job.\(name)")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Each part of the site, its answer time, open incidents and the last 90 days (`GET /api/status/overview`).
struct SitePage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel

    var body: some View {
        FiguresContent(model: model) { figures in
            PartContent(part: figures.site) { site in
                SiteCard(site: site)
                if !site.incidents.isEmpty {
                    BoardCard(title: l10n("admin.site.incidents"), icon: "exclamationmark.triangle") {
                        DividedRows(items: site.incidents) { incident in
                            BoardRow(
                                title: incident.title,
                                detail: DisplayFormat.meta(
                                    [
                                        l10n.name("admin.incident", incident.status),
                                        Figures.ago(incident.startedAt, figures.asOf, l10n.language),
                                    ], l10n.language), isAlert: true)
                        }
                    }
                }
                BoardCard(title: l10n("admin.site.parts"), icon: "square.stack.3d.up") {
                    DividedRows(items: site.parts.sorted { rank($0) < rank($1) }) { part in
                        HStack {
                            Image(systemName: part.health == .operational ? "checkmark.circle" : "exclamationmark.triangle.fill")
                                .foregroundStyle(style(part)).accessibilityHidden(true)
                            Text(part.name).foregroundStyle(Fanous.textPrimary)
                            Spacer()
                            if let time = part.milliseconds {
                                Text(l10n("admin.site.ms", DisplayFormat.number(time, l10n.language))).monospacedDigit()
                                    .foregroundStyle(Fanous.textMuted)
                            }
                            Text(l10n("admin.health.\(part.health.rawValue)")).foregroundStyle(style(part))
                        }
                        .fanousFont(.label)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-site")
    }

    private func rank(_ part: AdminSitePart) -> Int { part.health == .operational ? 1 : 0 }

    private func style(_ part: AdminSitePart) -> AnyShapeStyle {
        part.health == .operational ? AnyShapeStyle(Fanous.successText) : AnyShapeStyle(Fanous.errorText)
    }
}

/// Streams on air, the planned ones and the last ones.
struct LivePage: View {
    @Environment(\.l10n) private var l10n
    let model: BoardModel

    var body: some View {
        FiguresContent(model: model) { figures in
            PartContent(part: figures.live) { live in
                list("admin.live.onAir", "dot.radiowaves.left.and.right", live.onAir, figures, empty: "admin.live.none")
                list("admin.live.next", "calendar", live.next, figures, empty: "admin.live.nextNone")
                list("admin.live.finished", "checkmark.circle", live.finished, figures, empty: "admin.live.finishedNone")
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-live")
    }

    private func list(_ title: String, _ icon: String, _ streams: [AdminStream], _ figures: AdminFigures, empty: String)
        -> some View
    {
        BoardCard(title: l10n(title), icon: icon) {
            if streams.isEmpty {
                Text(l10n(empty)).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            } else {
                DividedRows(items: streams) { StreamRow(stream: $0, asOf: figures.asOf) }
            }
        }
    }
}
