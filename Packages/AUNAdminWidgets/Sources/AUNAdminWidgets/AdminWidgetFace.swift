import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import Foundation

/// One widget's words and numbers, ready to be drawn in any size. By reference: views keep copies of what they hold.
final class AdminWidgetFace: Sendable {
    /// A short figure with its name, across a large widget.
    struct Stat: Sendable, Identifiable {
        var name: String
        var value: String
        var isAlert = false
        var id: String { name }
    }

    struct Row: Sendable, Identifiable {
        var id: String
        var name: String
        var value = ""
        var detail: String?
        /// 0–1 of the whole, as a bar.
        var share: Double?
        var change: Double?
        /// The sign before the name, and a red value and detail unless one of them is told not to be.
        var isAlert = false
        var hasPlainValue = false
        var hasPlainDetail = false
        /// The neutral value where `value` does not fit beside the name; the sign then says that something is wrong.
        var brief: String?
        /// For a screen reader: always the full words.
        var spoken: [String?] { [name, fullValue ?? value, detail] }
        /// Of a row said `briefly`.
        var fullValue: String?
        var briefly: Row {
            guard let brief else { return self }
            var row = self
            (row.value, row.fullValue, row.hasPlainValue) = (brief, value, true)
            return row
        }
        /// Somebody's own words, of any length: they may end in "…". Any other name is always whole.
        var isTitle = false
        /// The page of the app this row opens.
        var path: String?
    }

    enum Chart: Sendable {
        case days(AdminDays, previous: [Double]?, WidgetChart.Style)
        case hours([Double])
        /// How well each day went.
        case uptime([Double?])
    }

    /// Nil in a widget that is a list.
    let headline: String?
    /// What the number is of.
    let caption: String
    let change: Double?
    /// The second thing to say: what is late, the forecast, the uptime.
    let aside: String?
    let isAlert: Bool
    /// The headline has nothing to do with the alarm: only `aside` is red.
    let hasPlainHeadline: Bool
    /// Only the headline is red.
    let hasPlainAside: Bool
    let chart: Chart?
    let meter: Double?
    let stats: [Stat]
    let rowsTitle: String?
    let rows: [Row]

    init(
        headline: String?, caption: String, change: Double? = nil, aside: String? = nil, isAlert: Bool = false,
        hasPlainHeadline: Bool = false, hasPlainAside: Bool = false, chart: Chart? = nil, meter: Double? = nil,
        stats: [Stat] = [], rowsTitle: String? = nil,
        rows: [Row] = []
    ) {
        self.headline = headline
        self.caption = caption
        self.change = change
        self.aside = aside
        self.isAlert = isAlert
        self.hasPlainHeadline = hasPlainHeadline
        self.hasPlainAside = hasPlainAside
        self.chart = chart
        self.meter = meter
        self.stats = stats
        self.rowsTitle = rowsTitle
        self.rows = rows
    }
}

/// Why a widget has no face although the app read numbers.
enum AdminWidgetGap: Error {
    case forbidden, unavailable

    var key: String { self == .forbidden ? "admin.widget.state.forbidden" : "admin.widget.state.failed" }
    var icon: String { self == .forbidden ? "lock" : "wifi.exclamationmark" }
}

extension AdminWidgetFace {
    /// As many rows as there is room for, in their order: one with an alarm is never left out for one without.
    func rows(most: Int) -> [Row] {
        let kept = Set((rows.filter(\.isAlert) + rows.filter { !$0.isAlert }).prefix(most).map(\.id))
        return rows.filter { kept.contains($0.id) }
    }
}

extension AdminPart {
    func get() throws(AdminWidgetGap) -> Value {
        switch self {
        case .ok(let value): value
        case .forbidden: throw .forbidden
        case .unavailable: throw .unavailable
        }
    }
}

extension L10n {
    /// The name of something the server lists by a code (`admin.meter`, `kv_writes`). A code newer than this app is shown as
    /// words instead of a missing text.
    public func name(_ group: String, _ code: String) -> String {
        let name = self("\(group).\(code)")
        return name.hasPrefix("⟦") ? code.replacingOccurrences(of: "_", with: " ") : name
    }
}

/// Makes the faces from the app's figures.
struct AdminWidgetFaces {
    let figures: AdminFigures
    let period: Int
    let preset: AdminWidgetPreset
    let l10n: L10n

    private var language: AppLanguage { l10n.language }
    private var days: String { l10n("widget.period", DisplayFormat.days(period, l10n)) }

    private func count(_ value: Int) -> String { DisplayFormat.count(value, language) }
    /// A dash for a number the server does not know now.
    private func count(_ value: Int?) -> String { value.map { count($0) } ?? "–" }
    private func count(_ value: Double) -> String { DisplayFormat.count(Int(value), language) }
    private func money(_ dollars: Double, cents: Bool = true) -> String {
        DisplayFormat.money(Decimal((dollars * 100).rounded()) / 100, currency: "USD", language, whole: !cents)
    }
    private func ago(_ date: Date) -> String {
        DisplayFormat.relative(date, to: figures.asOf, language, unitsStyle: .full)
    }
    private func trend(_ days: AdminDays, _ style: WidgetChart.Style = .area) -> AdminWidgetFace.Chart {
        .days(days.last(period), previous: style == .area ? Array(days.counts.dropLast(period).suffix(period)) : nil, style)
    }
    private func stat(_ key: String, _ value: String, alert: Bool = false) -> AdminWidgetFace.Stat {
        .init(name: l10n(key), value: value, isAlert: alert)
    }
    private func today(_ days: AdminDays) -> AdminWidgetFace.Stat { stat("admin.today", count(days.today)) }

    private func shares(_ shares: [AdminShare], _ names: String, _ text: (Double) -> String) -> [AdminWidgetFace.Row] {
        let total = max(shares.reduce(0) { $0 + $1.amount }, 1)
        return shares.map {
            .init(id: $0.id, name: l10n.name(names, $0.id), value: text($0.amount), share: $0.amount / total)
        }
    }

    func face(_ kind: AdminWidgetKind) throws(AdminWidgetGap) -> AdminWidgetFace {
        switch kind {
        case .overview: overview()
        case .attention: attention(try figures.waiting.get())
        case .health: health(try figures.site.get())
        case .live: live(try figures.live.get())
        case .jobs: jobs(try figures.jobs.get())
        case .users: users(try figures.users.get())
        case .visits: visits(try figures.visits.get())
        case .views: views(try figures.views.get())
        case .playback: playback(try figures.playback.get())
        case .content: content(try figures.content.get())
        case .costs: costs(try figures.costs.get())
        case .cloud: cloud(try figures.costs.get())
        case .newsletter: newsletter(try figures.newsletter.get())
        }
    }

    // MARK: Looking after the site

    private func attention(_ waiting: [AdminWaiting]) -> AdminWidgetFace {
        let rows = waiting.filter { !$0.isEmpty }.sorted {
            ($0.overdue > 0 ? 0 : 1, $0.oldest ?? .distantFuture) < ($1.overdue > 0 ? 0 : 1, $1.oldest ?? .distantFuture)
        }
        let late = rows.reduce(0) { $0 + $1.overdue }
        guard !rows.isEmpty else {
            return AdminWidgetFace(headline: l10n("admin.needs.none"), caption: l10n("admin.needs.none.message"))
        }
        return AdminWidgetFace(
            headline: count(rows.reduce(0) { $0 + $1.count }), caption: l10n("admin.widget.attention.caption"),
            aside: late > 0
                ? DisplayFormat.counted(late, "admin.needs.late", l10n)
                : rows.compactMap(\.oldest).min().map { l10n("admin.needs.oldest", ago($0)) },
            isAlert: late > 0, hasPlainHeadline: true,
            rows: rows.map { row in
                .init(
                    id: row.kind.rawValue, name: l10n("admin.waiting.\(row.kind.rawValue)"),
                    value: count(row.count) + (row.hasMore ? "+" : ""),
                    detail: row.overdue > 0
                        ? DisplayFormat.counted(row.overdue, "admin.needs.late", l10n) : row.oldest.map(ago),
                    isAlert: row.overdue > 0, hasPlainValue: true, path: Self.path(row.kind))
            })
    }

    static func path(_ kind: AdminWaiting.Kind) -> String {
        switch kind {
        case .reviews: "decisions/videos"
        case .signals: "decisions/text"
        case .contact: "decisions/messages"
        case .appeals, .kids, .reports, .access, .approvals, .categories: "decisions/\(kind.rawValue)"
        case .errors, .jobs: kind.rawValue
        }
    }

    private func health(_ site: AdminSiteFigures) -> AdminWidgetFace {
        let troubled = site.parts.filter { $0.health != .operational }
        return AdminWidgetFace(
            headline: troubled.first?.name ?? l10n("admin.site.allWork"),
            caption: troubled.first.map { l10n("admin.health.\($0.health.rawValue)") }
                ?? l10n(
                    "admin.site.working", DisplayFormat.number(site.working, language),
                    DisplayFormat.number(site.parts.count, language)),
            aside: site.uptime.map { l10n("admin.widget.uptime", DisplayFormat.percent($0, language, fraction: 0...2)) },
            isAlert: !troubled.isEmpty, hasPlainAside: true, chart: .uptime(site.days),
            rows: (troubled + site.parts.filter { $0.health == .operational }).map { part in
                .init(
                    id: part.id, name: part.name,
                    value: part.health == .operational
                        ? part.milliseconds.map { l10n("admin.site.ms", DisplayFormat.number($0, language)) } ?? ""
                        : l10n("admin.health.\(part.health.rawValue)"), isAlert: part.health != .operational)
            })
    }

    private func live(_ live: AdminLiveFigures) -> AdminWidgetFace {
        func row(_ stream: AdminStream, _ value: String) -> AdminWidgetFace.Row {
            .init(id: stream.id, name: stream.title ?? l10n("admin.live.private"), value: value, isTitle: true)
        }
        let next = live.next.map { stream in
            row(
                stream,
                DisplayFormat.meta(
                    [
                        // Beside the time, today's date only takes the title's room.
                        DisplayFormat.gregorian.isDate(stream.startedAt, inSameDayAs: figures.asOf)
                            ? nil : DisplayFormat.shortDay(stream.startedAt, language, now: figures.asOf),
                        DisplayFormat.date(stream.startedAt, .dateTime.hour().minute(), language),
                    ], language))
        }
        guard !live.onAir.isEmpty else {
            return AdminWidgetFace(
                headline: l10n("admin.widget.live.none"),
                caption: next.first.map { l10n("admin.widget.live.next", $0.value) } ?? l10n("admin.live.nextNone"), rows: next)
        }
        return AdminWidgetFace(
            headline: count(live.watching), caption: DisplayFormat.counted(live.total, "admin.live.watching", l10n),
            aside: live.onAir.map(\.peak).max().map { l10n("admin.live.peak", count($0)) },
            rowsTitle: l10n("admin.live.onAir"), rows: live.onAir.map { row($0, count($0.viewers)) } + next)
    }

    private func jobs(_ jobs: AdminJobFigures) -> AdminWidgetFace {
        let done = jobs.done.reduce(0, +)
        let idle = jobs.running + jobs.queued + jobs.waiting == 0
        return AdminWidgetFace(
            headline: idle ? l10n("admin.widget.jobs.idle") : count(jobs.running),
            caption: idle ? l10n("admin.widget.jobs.idle.caption", count(done)) : l10n("admin.widget.jobs.caption"),
            aside: jobs.failed > 0 ? l10n("admin.widget.jobs.failed", count(jobs.failed)) : nil, isAlert: jobs.failed > 0,
            // A red number of running jobs reads as so many failures.
            hasPlainHeadline: true, chart: .hours(jobs.done),
            stats: [
                stat("admin.job.queued", count(jobs.queued)), stat("admin.job.waiting", count(jobs.waiting)),
                stat("admin.widget.jobs.done", count(done)),
            ],
            rows: jobs.pipelines.map { pipeline in
                .init(
                    id: pipeline.id, name: l10n.name("admin.pipeline", pipeline.id),
                    value: count(pipeline.running + pipeline.queued),
                    detail: pipeline.failed > 0 ? l10n("admin.widget.jobs.failed", count(pipeline.failed)) : nil,
                    isAlert: pipeline.failed > 0, hasPlainValue: true)
            })
    }

    // MARK: People and viewing

    private func users(_ users: AdminUserFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: count(users.total), caption: l10n("admin.users.total"), change: users.joined.change(period),
            aside: l10n("admin.widget.new", count(users.joined.last(period).total)), chart: trend(users.joined, .bars),
            stats: [
                today(users.joined), stat("admin.users.creators", count(users.creators)),
                stat("admin.widget.withoutTier", count(users.withoutTier), alert: (users.withoutTier ?? 0) > 0),
            ])
    }

    private func visits(_ visits: AdminVisitFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: count(visits.visits.last(period).total), caption: days, change: visits.visits.change(period),
            aside: l10n("widget.today", count(visits.visits.today)), chart: trend(visits.visits),
            rowsTitle: l10n("admin.visits.sources"), rows: shares(visits.sources, "admin.source", count))
    }

    private func views(_ views: AdminViewFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: count(views.views.last(period).total), caption: days, change: views.views.change(period),
            aside: l10n("widget.today", count(views.views.today)), chart: trend(views.views),
            rowsTitle: l10n("admin.views.top"),
            rows: views.top.map { .init(id: $0.id, name: $0.title, value: count($0.views), change: $0.change, isTitle: true) })
    }

    private func playback(_ playback: AdminPlaybackFigures) -> AdminWidgetFace {
        let start =
            playback.startSeconds.map { l10n("admin.seconds", DisplayFormat.number($0, language, fraction: 1...1)) } ?? "–"
        return AdminWidgetFace(
            headline: count(playback.plays.last(period).total), caption: days, change: playback.plays.change(period),
            aside: l10n("widget.today", count(playback.plays.today)), chart: trend(playback.plays),
            stats: [
                stat("admin.playback.watched", ChartScale.watchTime(playback.watchSeconds, language)),
                stat("admin.playback.start", start), stat("admin.section.errors", count(playback.errors.last(period).total)),
            ])
    }

    private func content(_ content: AdminContentFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: count(content.videos + content.shorts), caption: l10n("admin.widget.content.caption"),
            change: content.added.change(period), aside: l10n("admin.widget.new", count(content.added.last(period).total)),
            chart: trend(content.added, .bars),
            stats: [
                stat("admin.content.shorts", count(content.shorts)), stat("admin.content.channels", count(content.channels)),
            ] + (content.storageBytes.map { [stat("admin.content.storage", DisplayFormat.fileSize($0, language))] } ?? []))
    }

    private func newsletter(_ letter: AdminNewsletterFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: count(letter.total), caption: l10n("admin.widget.newsletter.caption"), change: letter.joined.change(period),
            aside: l10n("admin.widget.new", count(letter.joined.last(period).total)), chart: trend(letter.joined, .bars),
            stats: [
                stat("admin.newsletter.english", count(letter.english)), stat("admin.newsletter.arabic", count(letter.arabic)),
                stat("admin.newsletter.sent", letter.lastSentAt.map(ago) ?? l10n("admin.never")),
            ])
    }

    // MARK: Money

    private func costs(_ costs: AdminCostFigures) -> AdminWidgetFace {
        AdminWidgetFace(
            headline: money(costs.monthToDate), caption: l10n("admin.costs.month"),
            aside: l10n("admin.widget.costs.forecast", money(costs.projected, cents: false)), isAlert: costs.isOver,
            chart: .days(costs.days, previous: nil, .bars), meter: costs.budget.map { costs.monthToDate / $0 },
            stats: [
                stat("admin.today", money(costs.days.today))
            ] + (costs.budget.map { [stat("admin.widget.costs.budget", money($0, cents: false))] } ?? []),
            rowsTitle: l10n("admin.costs.vendors"), rows: shares(costs.vendors, "admin.vendor") { money($0) })
    }

    private func cloud(_ costs: AdminCostFigures) -> AdminWidgetFace {
        let meters = costs.meters.sorted { $0.used / $0.included > $1.used / $1.included }
        guard let fullest = meters.first else {
            return AdminWidgetFace(headline: nil, caption: l10n("admin.costs.month"))
        }
        let share = fullest.used / fullest.included
        return AdminWidgetFace(
            headline: DisplayFormat.percent(share, language), caption: l10n.name("admin.meter", fullest.id),
            aside: l10n("admin.costs.month"), isAlert: share >= 1, meter: share,
            rows: meters.map { meter in
                let share = meter.used / meter.included
                return .init(
                    id: meter.id, name: l10n.name("admin.meter", meter.id), value: DisplayFormat.percent(share, language),
                    detail: l10n(
                        "admin.meter.of", DisplayFormat.compact(meter.used, language),
                        DisplayFormat.compact(meter.included, language)), share: share, isAlert: share >= 1)
            })
    }

    // MARK: The overview

    private func overview() -> AdminWidgetFace {
        AdminWidgetFace(
            headline: nil, caption: l10n(preset.titleKey),
            rows: preset.kinds.compactMap { kind in
                guard let face = try? face(kind), let headline = face.headline else { return nil }
                if kind == .jobs, let jobs = figures.jobs.value { return row(jobs) }
                if kind == .attention, face.isAlert, let late = face.aside { return row(late: late, of: headline) }
                return .init(
                    id: kind.rawValue, name: l10n(kind.titleKey), value: short(kind) ?? headline,
                    detail: kind == .health && face.isAlert ? headline : face.aside, change: face.change,
                    isAlert: face.isAlert, hasPlainValue: kind != .cloud, path: kind.path)
            })
    }

    /// What is late, in red; all that waits is only a number.
    private func row(late: String, of all: String) -> AdminWidgetFace.Row {
        .init(
            id: AdminWidgetKind.attention.rawValue, name: l10n(AdminWidgetKind.attention.titleKey), value: late,
            detail: l10n("admin.widget.attention.all", all), isAlert: true, hasPlainDetail: true, brief: all,
            path: AdminWidgetKind.attention.path)
    }

    /// One number with its word: what failed, or else what runs.
    private func row(_ jobs: AdminJobFigures) -> AdminWidgetFace.Row {
        let hasFailed = jobs.failed > 0
        let isIdle = jobs.running + jobs.queued + jobs.waiting == 0
        let running = isIdle ? l10n("admin.widget.jobs.idle") : l10n("admin.widget.jobs.running", count(jobs.running))
        return .init(
            id: AdminWidgetKind.jobs.rawValue, name: l10n(AdminWidgetKind.jobs.titleKey),
            value: hasFailed ? l10n("admin.widget.jobs.failed", count(jobs.failed)) : running,
            detail: hasFailed ? running : nil, isAlert: hasFailed, hasPlainDetail: true, path: AdminWidgetKind.jobs.path)
    }

    /// Cents, or the name of the part that is down, would push the line's own name out of a small widget.
    private func short(_ kind: AdminWidgetKind) -> String? {
        switch kind {
        case .costs: figures.costs.value.map { money($0.monthToDate, cents: false) }
        case .health:
            figures.site.value.map {
                l10n(
                    "admin.meter.of", DisplayFormat.number($0.working, language),
                    DisplayFormat.number($0.parts.count, language))
            }
        default: nil
        }
    }
}
