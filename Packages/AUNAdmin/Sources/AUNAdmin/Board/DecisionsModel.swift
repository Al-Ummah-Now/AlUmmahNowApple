import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// The queues a person decides: what waits of each kind, the item that is open, and the answer on its way. An item leaves
/// the lists only when the server has taken the answer.
@MainActor @Observable
final class DecisionsModel {
    struct Unread: Identifiable {
        let kind: AdminDecision.Kind
        let failure: AdminFailure
        var id: AdminDecision.Kind { kind }
    }

    /// Nil shows every kind.
    var kind: AdminDecision.Kind?
    /// Chosen in the list where the item lies beside it.
    var picked: String?
    let kinds: [AdminDecision.Kind]
    let checks = Fetched<[AdminCheck]>()

    private let lists: [AdminDecision.Kind: Fetched<AdminDecisionList>]
    /// Items read in full, by ID.
    @ObservationIgnored private var whole: [String: Fetched<AdminDecision>] = [:]
    /// Answered here, and so out of the lists until these are read again after the time given.
    private var answered: [String: Date] = [:]
    /// A message counts as answered on the server only once the reply has been sent, which takes a moment.
    static let sending: TimeInterval = 60
    @ObservationIgnored var now: () -> Date = { .now }
    private var language: AppLanguage
    private let service: any AdminDecisionServicing
    private let checkService: any AdminCheckServicing
    private let access: AdminAccess
    private let onFailure: (AdminFailure) -> Void
    /// Tells the rest of the app that something was decided: pages close, the counts are read again.
    @ObservationIgnored var onAnswered: (String) -> Void = { _ in }
    let action: ServerAction
    @ObservationIgnored private let toasts: ToastCenter

    init(
        service: any AdminDecisionServicing, checks checkService: any AdminCheckServicing, action: ServerAction,
        access: AdminAccess,
        language: AppLanguage, toasts: ToastCenter, onFailure: @escaping (AdminFailure) -> Void
    ) {
        self.service = service
        self.checkService = checkService
        self.action = action
        self.access = access
        self.language = language
        self.toasts = toasts
        self.onFailure = onFailure
        kinds = access.kinds
        lists = Dictionary(uniqueKeysWithValues: access.kinds.map { ($0, Fetched<AdminDecisionList>()) })
        for list in lists.values { list.onFailure = onFailure }
        checks.onFailure = onFailure
    }

    // MARK: Reading

    /// Every kind by itself, so a slow or broken one keeps nothing else from the page.
    func load(ifOlderThan seconds: TimeInterval = 0) async {
        await withTaskGroup(of: Void.self) { group in
            for kind in kinds where isOld(kind, seconds) { group.addTask { await self.load(kind) } }
            if checks.isOlder(than: seconds) { group.addTask { await self.loadChecks() } }
        }
    }

    private func isOld(_ kind: AdminDecision.Kind, _ seconds: TimeInterval) -> Bool {
        lists[kind].map { $0.isOlder(than: seconds) || $0.failure != nil } ?? false
    }

    func load(_ kind: AdminDecision.Kind) async {
        guard let list = lists[kind] else { return }
        // What was answered before this reading is no longer in the server's list; what is answered during it may be.
        let settled = answered.filter { $0.value <= now() && AdminDecision.parse($0.key)?.kind == kind }.keys
        await list.load { [service, language] in try await service.list(kind, language) }
        if list.failure == nil { for id in settled { answered[id] = nil } }
    }

    func loadChecks() async { await checks.load { [checkService] in try await checkService.checks() } }

    func reload(_ language: AppLanguage) async {
        self.language = language
        for item in whole.values { item.clear() }
        for list in lists.values where list.value != nil { list.clear() }
        await load()
    }

    /// The item in full; made when a page asks for it, so that the page can wait on it.
    func detail(_ id: String) -> Fetched<AdminDecision> {
        if let known = whole[id] { return known }
        let made = Fetched<AdminDecision>()
        made.onFailure = onFailure
        whole[id] = made
        return made
    }

    func loadDetail(_ id: String) async {
        guard let (kind, ref) = AdminDecision.parse(id) ?? listed(id).map({ ($0.kind, $0.ref) }), kinds.contains(kind)
        else { return }
        await detail(id).load { [service, language] in try await service.detail(kind, ref, language) }
    }

    func video(_ item: AdminDecision) async throws -> [URL] { try await service.video(item) }

    /// The row of an item, for its page to show at once.
    func listed(_ id: String) -> AdminDecision? {
        for kind in kinds {
            if let item = lists[kind]?.value?.items.first(where: { $0.id == id }) { return item }
        }
        return nil
    }

    // MARK: Lists

    /// What waits of the chosen kind, the overdue first and then the longest wait.
    var open: [AdminDecision] {
        let now = Date.now
        return (kind.map { [$0] } ?? kinds).flatMap { lists[$0]?.value?.items ?? [] }.filter { answered[$0.id] == nil }
            .sorted {
                let late = ($0.isLate(now), $1.isLate(now))
                return late.0 != late.1 ? late.0 : ($0.since ?? .distantPast) < ($1.since ?? .distantPast)
            }
    }

    /// The item beside the list: the chosen one, else the first.
    var beside: AdminDecision? {
        let items = open
        return items.first { $0.id == picked } ?? items.first
    }

    private var shown: [AdminDecision.Kind] { kind.map { [$0] } ?? kinds }

    /// Nothing has answered yet.
    var isWaiting: Bool { shown.allSatisfy { lists[$0]?.value == nil && lists[$0]?.failure == nil } }
    /// The shown kinds that could not be read, for a line above the others.
    var failed: [Unread] {
        shown.compactMap { kind in lists[kind]?.failure.map { Unread(kind: kind, failure: $0) } }
    }
    /// Why there is nothing at all to show, when every shown kind failed.
    var failure: AdminFailure? { failed.count == shown.count ? failed.first?.failure : nil }
    /// The server has more than what is listed.
    var hasMore: Bool { shown.contains { lists[$0]?.value?.hasMore == true } }

    /// How many wait, as the server counts them; nil until it has.
    func count(_ kind: AdminDecision.Kind) -> Int? {
        guard let list = lists[kind]?.value else { return nil }
        let gone = list.items.count { answered[$0.id] != nil }
        return max(0, (list.total ?? list.items.count) - gone)
    }

    /// The count is of the first page only.
    func isAtLeast(_ kind: AdminDecision.Kind) -> Bool { lists[kind]?.value.map { $0.total == nil } ?? false }

    // MARK: Answers

    /// The answers this account may give; the server decides again.
    func answers(_ item: AdminDecision) -> (first: [AdminAnswer], more: [AdminAnswer]) {
        access.mayAnswer(item.kind) ? (item.answers, item.moreAnswers) : ([], [])
    }

    /// Why the item has no answers here, a key of the strings; nil when it has some.
    func closed(_ item: AdminDecision) -> String? {
        if !access.mayAnswer(item.kind) { return "admin.closed.readOnly" }
        return item.answers.isEmpty && item.moreAnswers.isEmpty ? "admin.closed.\(item.closed ?? "readOnly")" : nil
    }

    /// True once the server has taken the answer. Until then, and when it refuses, everything stays as it was. A reply that
    /// was kept although its email failed is taken too: written again, it would go out twice.
    @discardableResult
    func answer(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String? = nil, choice: String? = nil, _ l10n: L10n
    ) async -> Bool {
        // Refused because it has changed: show it as it is now, next to why the answer did not count.
        let readAgain = {
            await self.loadDetail(item.id)
            await self.load(item.kind)
        }
        let outcome = await action.run(item.id, readAgain: readAgain) { [service] in
            try await service.decide(item, answer, text: text, choice: choice)
        }
        guard let outcome else { return action.refusal?.key == "admin.refused.reply_not_sent" }
        let name = item.name(l10n)
        if answer == .sendAgain {
            // Decides nothing: the message is shown as it is now, without the email that is on its way.
            toasts.show(l10n("admin.answer.sendAgain.done", name))
            await readAgain()
            return true
        }
        if outcome == .sentForApproval {
            toasts.show(l10n("admin.answer.sentForApproval", name))
        } else {
            answered[item.id] = answer == .reply ? now().addingTimeInterval(Self.sending) : .distantPast
            whole[item.id] = nil
            toasts.show(l10n("admin.answer.\(answer.rawValue).done", name))
        }
        onAnswered(item.id)
        Task { await load(item.kind) }
        return true
    }

    // MARK: Checks

    /// How a check is set; nil until that is known.
    func state(_ check: AdminCheck.Kind) -> AdminCheck.State? { checks.value?.first { $0.kind == check }?.state }

    func set(_ check: AdminCheck.Kind, _ state: AdminCheck.State, _ l10n: L10n) async {
        // Read again after a refusal: it may have been changed although nothing came back.
        let now = await action.run(check.rawValue, readAgain: { await self.loadChecks() }) { [checkService] in
            try await checkService.set(check, state)
        }
        guard let now else { return }
        await checks.load { [current = checks.value ?? []] in current.map { $0.kind == check ? now : $0 } }
        toasts.show(l10n("admin.checks.saved"))
    }
}

extension AdminDecision {
    func isLate(_ now: Date = .now) -> Bool { due.map { $0 < now } ?? false }

    /// What to call it: its title, or what it is when it has none or may not be shown.
    func name(_ l10n: L10n) -> String {
        if isWithheld { return l10n("admin.item.withheld") }
        return title.isEmpty ? l10n("admin.item.nameless") : title
    }
}
