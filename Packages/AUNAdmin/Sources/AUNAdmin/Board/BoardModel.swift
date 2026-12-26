import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// What the figures page shows.
struct FigureAsked: Hashable {
    let figure: AdminFigure
    let period: Int
}

/// The cards of the first page, in their usual order.
enum OverviewCard: CaseIterable { case needs, site, costs, today, live, jobs }

/// Where the person is in the app, what they filtered and what they decided.
@MainActor @Observable
final class BoardModel {
    /// The figures of the first page, the site's status and the live streams.
    let overview = Fetched<AdminFigures>()
    /// The figures page: the kind and period shown now.
    let figures = Fetched<AdminFigures>()
    let decisions: DecisionsModel
    let work: WorkModel
    let people: PeopleModel
    let alerts: AlertsModel
    /// What is on its way to the server, on whatever page.
    let action: ServerAction
    let access: AdminAccess
    let site: URL
    var section: AdminSection {
        didSet { if section != .settings { tab = section } }
    }
    /// The iPhone tab under the settings.
    private(set) var tab: AdminSection
    var paths: [AdminSection: [AdminRoute]] = [:]
    /// A sidebar instead of tabs, and an item beside its list.
    var isWide = false
    var showsJobs = false
    var showsChannels = false
    var figure: AdminFigure = .costs {
        // The old kind's answer says nothing about the new one.
        didSet { if figure != oldValue { figures.clear() } }
    }
    var period = 30
    var search = ""
    private let reader: any AdminFigureReading
    private(set) var language: AppLanguage
    @ObservationIgnored let toasts: ToastCenter

    init(
        services: AdminServices, language: AppLanguage, profile: StaffProfile?, toasts: ToastCenter,
        onFailure: @escaping (AdminFailure) -> Void = { _ in }
    ) {
        reader = services.figures
        site = services.site
        self.language = language
        self.toasts = toasts
        access = AdminAccess(profile)
        action = ServerAction(onFailure: onFailure)
        decisions = DecisionsModel(
            service: services.decisions, checks: services.checks, action: action, access: access, language: language,
            toasts: toasts, onFailure: onFailure)
        work = WorkModel(
            service: services.work, action: action, access: access, language: language, toasts: toasts, onFailure: onFailure)
        people = PeopleModel(
            service: services.people, action: action, access: access, language: language, toasts: toasts,
            onFailure: onFailure)
        alerts = AlertsModel(service: services.alerts, action: action, onFailure: onFailure)
        section = access.sections.first ?? .decisions
        tab = access.sections.first ?? .decisions
        figure = access.figures.first ?? .visits
        showsJobs = !access.seesErrors
        overview.onFailure = onFailure
        decisions.onAnswered = { [weak self] id in
            self?.close(.decision(id))
            Task { [weak self] in await self?.loadOverview() }
        }
        work.onChanged = { [weak self] closed in
            if let closed { self?.close(.cause(closed)) }
            Task { [weak self] in await self?.loadOverview() }
        }
        figures.onFailure = onFailure
    }

    /// The server names parts and titles in one language, so a change of language reads them again.
    func reload(_ language: AppLanguage) async {
        self.language = language
        await loadOverview()
        if figures.value != nil { await loadFigures() }
        await decisions.reload(language)
        await work.reload(language)
        await people.reload(language)
    }

    // MARK: Figures

    func loadOverview(ifOlderThan seconds: TimeInterval = 0) async {
        guard overview.isOlder(than: seconds) || overview.failure != nil else { return }
        await overview.load { [reader, language] in try await reader.overview(language) }
    }

    /// Costs are of the month, whatever period is chosen.
    var figureAsked: FigureAsked { FigureAsked(figure: figure, period: figure == .costs ? 30 : period) }

    func loadFigures() async {
        let asked = figureAsked
        await figures.load { [reader, language] in try await reader.figures(asked.figure, days: asked.period, language) }
    }

    // MARK: Overview

    var siteIsTroubled: Bool { overview.value?.site.value?.parts.contains { $0.health != .operational } ?? false }
    var costsAreOver: Bool { overview.value?.costs.value?.isOver ?? false }

    /// The first page's cards this account may see: a broken site and costs over the budget come before everything else.
    var overviewCards: [OverviewCard] {
        guard let figures = overview.value else { return [] }
        let seen = OverviewCard.allCases.filter {
            switch $0 {
            case .needs, .today: true
            case .site: access.seesSite && figures.site.value != nil
            case .costs: access.figures.contains(.costs) && figures.costs.value != nil
            case .live: figures.live.value != nil
            case .jobs: access.seesJobs && figures.jobs.value != nil
            }
        }
        return seen.filter(isAlarm) + seen.filter { !isAlarm($0) }
    }

    func isAlarm(_ card: OverviewCard) -> Bool {
        switch card {
        case .site: siteIsTroubled
        case .costs: costsAreOver
        case .needs, .today, .live, .jobs: false
        }
    }

    // MARK: Decisions

    /// The rows of "Needs you now", as the server counts them.
    var waiting: [AdminWaiting] {
        (overview.value?.waiting.value ?? []).filter { access.sees($0.kind) && !$0.isEmpty }.sorted {
            ($0.overdue > 0 ? 0 : 1, -$0.count) < ($1.overdue > 0 ? 0 : 1, -$1.count)
        }
    }

    /// How many decisions wait: what the queues say once they are read, before that the overview's counts.
    var decisionCount: Int {
        let counted = Dictionary(
            (overview.value?.waiting.value ?? []).compactMap { row in row.kind.decision.map { ($0, row.count) } },
            uniquingKeysWith: { first, _ in first })
        return decisions.kinds.reduce(0) { $0 + (decisions.count($1) ?? counted[$1] ?? 0) }
    }

    /// Leaves the page of something that is gone.
    private func close(_ route: AdminRoute) {
        for section in paths.keys { paths[section]?.removeAll { $0 == route } }
    }

    // MARK: Errors, jobs

    /// How many reasons and jobs need somebody: what their pages say once they are read, before that the overview's counts.
    var brokenCount: Int {
        func counted(_ kind: AdminWaiting.Kind) -> Int { waiting.first { $0.kind == kind }?.count ?? 0 }
        return (work.causes.value?.total ?? counted(.errors)) + (work.jobs.value?.failed ?? counted(.jobs))
    }

    // MARK: Ways

    func path(_ section: AdminSection) -> [AdminRoute] { paths[section] ?? [] }

    /// The review of a video on screen now, for the record of screenshots and recordings.
    var openReviewID: String? {
        let id: String? =
            switch path(section).last {
            case .decision(let id): id
            case nil where section == .decisions && isWide: decisions.beside?.id
            default: nil
            }
        guard let id, let item = AdminDecision.parse(id), item.kind == .videos else { return nil }
        return item.ref
    }

    func show(_ route: AdminRoute) { paths[section, default: []].append(route) }

    /// Opens a page from a tile, a widget or an alert, if this account may see it.
    func open(_ page: AdminPage) {
        switch page {
        case .section(let section): go(section)
        case .decisions(let kind):
            guard access.kinds.contains(kind) else { return }
            decisions.kind = kind
            go(.decisions)
        case .reviews(let tab):
            guard access.kinds.contains(.videos) else { return }
            decisions.kind = .videos
            go(.decisions, .reviews(tab))
        case .jobs:
            guard access.seesJobs else { return }
            showsJobs = true
            go(.errors)
        case .channels:
            showsChannels = true
            go(.people)
        case .figure(let figure):
            guard access.figures.contains(figure) else { return }
            self.figure = figure
            go(.figures)
        case .site: if access.seesSite { go(.overview, .site) }
        case .live: go(.overview, .live)
        case .checks: go(.settings, .checks)
        case .alerts: go(.settings, .alerts)
        case .widgets: go(.settings, .widgets)
        case .item(let name, let id): openItem(name, id)
        }
    }

    private func openItem(_ name: String, _ id: String) {
        switch name {
        case "decision": go(.decisions, .decision(id))
        case "cause": go(.errors, .cause(id))
        case "job": go(.errors, .job(id))
        case "person": go(.people, .person(id))
        case "channel": go(.people, .channel(id))
        default: break
        }
    }

    private func go(_ section: AdminSection, _ route: AdminRoute? = nil) {
        guard access.sections.contains(section) else { return }
        self.section = section
        paths[section] = route.map { [$0] } ?? []
    }
}
