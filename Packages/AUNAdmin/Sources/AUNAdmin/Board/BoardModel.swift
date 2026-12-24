import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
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
    private(set) var board: AdminBoard
    let access: AdminAccess
    var section: AdminSection {
        didSet { if section != .settings { tab = section } }
    }
    /// The iPhone tab under the settings.
    private(set) var tab: AdminSection
    var paths: [AdminSection: [AdminRoute]] = [:]
    /// Nil shows every kind.
    var kind: AdminDecision.Kind?
    var showsJobs = false
    var jobState: AdminJob.State?
    var showsChannels = false
    var figure: AdminFigure = .costs {
        // The old kind's answer says nothing about the new one.
        didSet { if figure != oldValue { figures.clear() } }
    }
    var period = 30
    var search = ""
    /// Which alerts this person gets, and how often the widgets get new numbers.
    var alerts: Set<AdminAlert> = [.reviews, .errors, .approvals, .costBudget, .costSpike]
    var frequency = WidgetFrequency.often
    private(set) var checks: [AdminCheck.Kind: AdminCheck.State]
    /// Answered here, and so out of the lists.
    private(set) var answered: Set<String> = []
    private let reader: any AdminFigureReading
    private(set) var language: AppLanguage
    private let source: @Sendable (AppLanguage) -> AdminBoard
    @ObservationIgnored let toasts: ToastCenter

    init(
        figures reader: any AdminFigureReading, source: @escaping @Sendable (AppLanguage) -> AdminBoard,
        language: AppLanguage, profile: StaffProfile?, toasts: ToastCenter,
        onFailure: @escaping (AdminFailure) -> Void = { _ in }
    ) {
        self.reader = reader
        self.language = language
        self.source = source
        self.toasts = toasts
        let board = source(language)
        self.board = board
        access = AdminAccess(profile)
        checks = Dictionary(uniqueKeysWithValues: board.checks.map { ($0.kind, $0.state) })
        section = access.sections.first ?? .decisions
        tab = access.sections.first ?? .decisions
        figure = access.figures.first ?? .visits
        showsJobs = !access.seesErrors
        overview.onFailure = onFailure
        figures.onFailure = onFailure
    }

    /// The server names parts and titles in one language, so a change of language reads them again.
    func reload(_ language: AppLanguage) async {
        self.language = language
        board = source(language)
        await loadOverview()
        if figures.value != nil { await loadFigures() }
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

    /// What waits, the overdue first and then the longest wait.
    var open: [AdminDecision] {
        let kinds = Set(access.kinds)
        return board.decisions.filter { kinds.contains($0.kind) && !answered.contains($0.id) }.sorted {
            let late = (isLate($0), isLate($1))
            return late.0 != late.1 ? late.0 : $0.since < $1.since
        }
    }

    var listed: [AdminDecision] { kind.map { kind in open.filter { $0.kind == kind } } ?? open }

    func isLate(_ item: AdminDecision) -> Bool { item.due.map { $0 < board.figures.asOf } ?? false }
    func count(_ kind: AdminDecision.Kind) -> Int { open.count { $0.kind == kind } }
    func decision(_ id: String) -> AdminDecision? { board.decisions.first { $0.id == id } }

    /// The rows of "Needs you now", as the server counts them.
    var waiting: [AdminWaiting] {
        (overview.value?.waiting.value ?? []).filter { access.sees($0.kind) && !$0.isEmpty }.sorted {
            ($0.overdue > 0 ? 0 : 1, -$0.count) < ($1.overdue > 0 ? 0 : 1, -$1.count)
        }
    }

    func answer(_ item: AdminDecision, _ answer: AdminAnswer, _ l10n: L10n) {
        finish(item.id, l10n("admin.answer.\(answer.rawValue).done", item.title), l10n)
    }

    /// Takes something out of the lists, with a way back.
    func finish(_ id: String, _ text: String, _ l10n: L10n) {
        answered.insert(id)
        paths[section]?.removeAll { $0 == .decision(id) || $0 == .cause(id) || $0 == .job(id) }
        toasts.show(text, actionTitle: l10n("admin.undo")) { [weak self] in self?.answered.remove(id) }
    }

    // MARK: Errors, jobs, checks

    var causes: [AdminCause] { board.causes.filter { !answered.contains($0.id) } }
    var failedJobs: [AdminJob] { board.jobs.filter { $0.state == .failed && !answered.contains($0.id) } }

    func state(_ check: AdminCheck.Kind) -> AdminCheck.State { checks[check] ?? .off }
    func set(_ check: AdminCheck.Kind, _ state: AdminCheck.State) { checks[check] = state }

    // MARK: Ways

    func path(_ section: AdminSection) -> [AdminRoute] { paths[section] ?? [] }

    func show(_ route: AdminRoute) { paths[section, default: []].append(route) }

    /// Opens a page from a tile, a widget or an alert, if this account may see it.
    func open(_ page: AdminPage) {
        switch page {
        case .section(let section): go(section)
        case .decisions(let kind):
            guard access.kinds.contains(kind) else { return }
            self.kind = kind
            go(.decisions)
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
