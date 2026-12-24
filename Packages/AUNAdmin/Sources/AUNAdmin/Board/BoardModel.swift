import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import Foundation
import Observation

/// The cards of the first page, in their usual order.
enum OverviewCard: CaseIterable { case needs, site, costs, today, live, jobs }

/// Where the person is in the app, what they filtered and what they decided.
@MainActor @Observable
final class BoardModel {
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
    var figure: AdminFigure = .costs
    var period = 30
    var search = ""
    /// Which alerts this person gets, and how often the widgets get new numbers.
    var alerts: Set<AdminAlert> = [.reviews, .errors, .approvals, .costBudget, .costSpike]
    var frequency = WidgetFrequency.often
    private(set) var checks: [AdminCheck.Kind: AdminCheck.State]
    /// Answered here, and so out of the lists.
    private(set) var answered: Set<String> = []
    private let source: @Sendable (AppLanguage) -> AdminBoard
    @ObservationIgnored let toasts: ToastCenter

    init(
        source: @escaping @Sendable (AppLanguage) -> AdminBoard, language: AppLanguage, profile: StaffProfile?,
        toasts: ToastCenter
    ) {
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
    }

    func reload(_ language: AppLanguage) { board = source(language) }

    // MARK: Overview

    var siteIsTroubled: Bool { board.figures.site.value?.parts.contains { $0.health != .operational } ?? false }
    var costsAreOver: Bool { board.figures.costs.value.map { $0.projected > $0.budget } ?? false }

    /// The first page's cards this account may see: a broken site and costs over the budget come before everything else.
    var overviewCards: [OverviewCard] {
        let seen = OverviewCard.allCases.filter {
            switch $0 {
            case .needs, .today: true
            case .site: access.seesSite && board.figures.site.value != nil
            case .costs: access.figures.contains(.costs) && board.figures.costs.value != nil
            case .live: board.figures.live.value != nil
            case .jobs: access.seesJobs && board.figures.jobs.value != nil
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

    /// The rows of "Needs you now", each with what is really left of it.
    var waiting: [AdminWaiting] {
        (board.figures.waiting.value ?? []).compactMap { row in
            guard access.sees(row.kind) else { return nil }
            var row = row
            if let kind = row.kind.decision { row.count = count(kind) }
            if row.kind == .errors { row.count = causes.count }
            if row.kind == .jobs { row.count = failedJobs.count }
            return row.isEmpty ? nil : row
        }
        .sorted { ($0.overdue > 0 ? 0 : 1, -$0.count) < ($1.overdue > 0 ? 0 : 1, -$1.count) }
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
