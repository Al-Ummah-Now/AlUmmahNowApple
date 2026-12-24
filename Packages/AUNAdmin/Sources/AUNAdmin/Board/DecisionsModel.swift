import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// The queues a person decides: what waits of each kind, the item that is open, and the answer on its way. An item leaves
/// the lists only when the server has taken the answer.
@MainActor @Observable
final class DecisionsModel {
    /// Why an answer did not count, for the item it was about.
    struct Refusal: Equatable {
        let id: String
        /// A key of the strings.
        let key: String
    }

    struct Unread: Identifiable {
        let kind: AdminDecision.Kind
        let failure: AdminFailure
        var id: AdminDecision.Kind { kind }
    }

    /// Nil shows every kind.
    var kind: AdminDecision.Kind?
    let kinds: [AdminDecision.Kind]
    let checks = Fetched<[AdminCheck]>()
    /// The item whose answer is on its way.
    private(set) var sending: String?
    private(set) var refusal: Refusal?
    private(set) var checkBeingSet: AdminCheck.Kind?
    private(set) var checkRefused = false

    private let lists: [AdminDecision.Kind: Fetched<AdminDecisionList>]
    /// Items read in full, by ID.
    @ObservationIgnored private var whole: [String: Fetched<AdminDecision>] = [:]
    /// Answered here, and so out of the lists until these are read again.
    private var answered: Set<String> = []
    private var language: AppLanguage
    private let service: any AdminDecisionServicing
    private let checkService: any AdminCheckServicing
    private let access: AdminAccess
    private let onFailure: (AdminFailure) -> Void
    /// Tells the rest of the app that something was decided: pages close, the counts are read again.
    @ObservationIgnored var onAnswered: (String) -> Void = { _ in }
    /// Asks for a new sign-in; true when it was given.
    @ObservationIgnored var signInAgain: () async -> Bool = { false }
    @ObservationIgnored var isOffline: () -> Bool = { false }
    @ObservationIgnored private let toasts: ToastCenter

    init(
        service: any AdminDecisionServicing, checks checkService: any AdminCheckServicing, access: AdminAccess,
        language: AppLanguage, toasts: ToastCenter, onFailure: @escaping (AdminFailure) -> Void
    ) {
        self.service = service
        self.checkService = checkService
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
        let before = answered
        await list.load { [service, language] in try await service.list(kind, language) }
        if list.failure == nil { answered.subtract(before.filter { AdminDecision.parse($0)?.kind == kind }) }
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
        return (kind.map { [$0] } ?? kinds).flatMap { lists[$0]?.value?.items ?? [] }.filter { !answered.contains($0.id) }
            .sorted {
                let late = ($0.isLate(now), $1.isLate(now))
                return late.0 != late.1 ? late.0 : ($0.since ?? .distantPast) < ($1.since ?? .distantPast)
            }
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
        let gone = list.items.count { answered.contains($0.id) }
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

    func forgetRefusal() { refusal = nil }

    /// True once the server has taken the answer. Until then, and when it refuses, everything stays as it was.
    @discardableResult
    func answer(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String? = nil, choice: String? = nil, _ l10n: L10n
    ) async -> Bool {
        guard sending == nil else { return false }
        refusal = nil
        guard !isOffline() else {
            refusal = Refusal(id: item.id, key: "admin.refused.offline")
            return false
        }
        sending = item.id
        defer { sending = nil }
        do {
            let outcome = try await decide(item, answer, text: text, choice: choice)
            let name = item.name(l10n)
            if outcome == .sentForApproval {
                toasts.show(l10n("admin.answer.sentForApproval", name))
            } else {
                answered.insert(item.id)
                whole[item.id] = nil
                toasts.show(l10n("admin.answer.\(answer.rawValue).done", name))
            }
            onAnswered(item.id)
            Task { await load(item.kind) }
            return true
        } catch {
            await refuse(item, error)
            return false
        }
    }

    private func decide(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
    ) async throws -> AdminDecisionOutcome {
        do {
            return try await service.decide(item, answer, text: text, choice: choice)
        } catch ReviewError.stepUpRequired {
            guard await signInAgain() else { throw ReviewError.stepUpRequired }
            return try await service.decide(item, answer, text: text, choice: choice)
        }
    }

    private func refuse(_ item: AdminDecision, _ error: any Error) async {
        let refusal = error as? AdminRefusal
        let failure = AdminFailure(error)
        let name =
            switch error {
            case is AdminRefusal: refusal?.code ?? "failed"
            case ReviewError.stepUpRequired: "signIn"
            case CoreError.notFound: "gone"
            // The answer may have arrived although nothing came back.
            case CoreError.offline: "unconfirmed"
            default: failure == .forbidden ? "forbidden" : "failed"
            }
        AUNLog.admin.error("An answer was refused: \(name, privacy: .public)")
        self.refusal = Refusal(id: item.id, key: "admin.refused.\(name)")
        if failure == .signedOut { onFailure(failure) }
        // Show it as it is now, next to why the answer did not count.
        if refusal?.itemHasChanged == true || failure == .offline || failure == .missing {
            await loadDetail(item.id)
            await load(item.kind)
        }
    }

    // MARK: Checks

    /// How a check is set; nil until that is known.
    func state(_ check: AdminCheck.Kind) -> AdminCheck.State? { checks.value?.first { $0.kind == check }?.state }

    func set(_ check: AdminCheck.Kind, _ state: AdminCheck.State, _ l10n: L10n) async {
        guard checkBeingSet == nil else { return }
        checkBeingSet = check
        checkRefused = false
        defer { checkBeingSet = nil }
        do {
            let now = try await checkService.set(check, state)
            await checks.load { [current = checks.value ?? []] in current.map { $0.kind == check ? now : $0 } }
            toasts.show(l10n("admin.checks.saved"))
        } catch {
            AUNLog.admin.error("A check was not changed: \(AdminFailure(error).name, privacy: .public)")
            checkRefused = true
            if AdminFailure(error) == .signedOut { onFailure(.signedOut) }
            // It may have been changed although nothing came back.
            await loadChecks()
        }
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
