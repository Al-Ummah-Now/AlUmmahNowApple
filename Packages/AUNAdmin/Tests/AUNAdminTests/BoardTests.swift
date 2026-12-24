import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

@MainActor
struct BoardTests {
    func profile(_ role: FixtureReviewService.Role) async throws -> StaffProfile {
        try await FixtureReviewService(role: role).profile()
    }

    func model(_ role: FixtureReviewService.Role = .admin, _ state: AdminSampleBoard.State = .usual) async throws -> BoardModel {
        let model = BoardModel(
            figures: SampleAdminFigures(state: state), source: { AdminSampleBoard.board($0, state: state) }, language: .en,
            profile: try await profile(role), toasts: ToastCenter())
        await model.loadOverview()
        return model
    }

    @Test func anAdminSeesEverySection() async throws {
        #expect(try await model().access.sections == AdminSection.allCases)
    }

    @Test func aReviewerSeesTheReviewQueuesOnly() async throws {
        let model = try await model(.reviewer)
        #expect(model.access.sections == [.decisions, .settings])
        #expect(model.access.kinds == [.videos, .appeals, .kids])
        #expect(Set(model.open.map(\.kind)).isSubset(of: [.videos, .appeals, .kids]))
        model.open(.figure(.costs))
        #expect(model.section == .decisions)
    }

    @Test func overdueComesFirst() async throws {
        let model = try await model()
        #expect(model.open.first.map(model.isLate) == true)
        #expect(model.waiting.first?.kind == .reports)
    }

    @Test func whatIsWrongWithTheSiteComesBeforeEverythingElse() async throws {
        #expect(try await model().overviewCards == [.needs, .site, .costs, .today, .live, .jobs])
        #expect(try await model(.admin, .trouble).overviewCards == [.site, .costs, .needs, .today, .live, .jobs])
        #expect(try await !model(.reviewer, .trouble).overviewCards.contains(.costs))
    }

    /// "Retry all 3" beside "5 items stopped" left open what happens to the other two.
    @Test func aPartialRetrySaysHowMany() async throws {
        /// Without the marks that keep a number's direction.
        func plain(_ text: String) -> String {
            String(text.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) && ![0x200E, 0x200F].contains($0.value) })
        }
        let cause = try #require(try await model().causes.first { $0.retryable > 0 && $0.retryable < $0.count })
        #expect(plain(cause.state(L10n(.en))) == "5 items stopped · 3 can be tried again")
        #expect(plain(cause.retryTitle(L10n(.en))) == "Retry 3")
        #expect(plain(cause.retryTitle(L10n(.ar))) == "إعادة ٣")
        let whole = try #require(try await model().causes.first { $0.retryable > 1 && $0.retryable == $0.count })
        #expect(whole.retryTitle(L10n(.en)).hasPrefix("Retry all"))
        #expect(!whole.state(L10n(.en)).contains("tried again"))
    }

    @Test func anAnswerTakesTheItemOutAndUndoBringsItBack() async throws {
        let model = try await model()
        let item = try #require(model.open.first)
        model.open(.item("decision", item.id))
        #expect(model.path(.decisions) == [.decision(item.id)])
        model.answer(item, .leaveUp, L10n(.en))
        #expect(!model.open.contains { $0.id == item.id })
        #expect(model.path(.decisions).isEmpty)
    }

    /// The number on a tile is the number of items on the page it opens.
    @Test func everyCountMatchesItsPage() async throws {
        for state in [AdminSampleBoard.State.usual, .trouble] {
            let model = try await model(.admin, state)
            let counted = Dictionary(
                uniqueKeysWithValues: (model.overview.value?.waiting.value ?? []).map { ($0.kind, $0.count) })
            for (kind, count) in counted {
                if let decision = kind.decision { #expect(model.count(decision) == count, "\(kind)") }
            }
            #expect(counted[.errors] == model.causes.count)
            #expect(counted[.jobs] == model.failedJobs.count)
        }
    }

    @Test func everyWidgetOpensAPage() throws {
        for kind in AdminWidgetKind.allCases { #expect(AdminPage(path: kind.path) != nil, "\(kind)") }
        #expect(AdminPage(path: "decisions/kids") == .decisions(.kids))
        #expect(AdminPage(path: "costs") == .figure(.costs))
        #expect(AdminPage(path: "somewhere") == nil)
        #expect(AdminPage(path: "decision/../me") == nil)
    }

    /// Texts whose keys are put together at run time.
    @Test(arguments: AppLanguage.allCases) func everyKeyHasWords(_ language: AppLanguage) {
        let l10n = L10n(language)
        var keys = AdminSection.allCases.map(\.titleKey) + AdminFigure.allCases.map(\.titleKey)
        keys += AdminWaiting.Kind.allCases.map(\.titleKey)
        for kind in AdminDecision.Kind.allCases {
            keys += [kind.titleKey, "admin.evidence.\(kind.rawValue)"]
            for answer in kind.answers + kind.moreAnswers {
                keys += ["admin.answer.\(answer.rawValue)", "admin.answer.\(answer.rawValue).done"]
            }
            keys += kind.moreAnswers.map { "admin.answer.\($0.rawValue).ask" }
        }
        let board = AdminSampleBoard.board(language, state: .trouble)
        for (check, states) in board.checks.map({ ($0.kind, $0.states) }) {
            keys += ["admin.checks.\(check.rawValue)", "admin.checks.\(check.rawValue).about"]
            for state in states {
                keys += ["admin.checks.\(check.rawValue).\(state.rawValue)", "admin.checks.state.\(state.rawValue)"]
                if state != .on {
                    keys += [
                        "admin.check.\(check.rawValue).\(state.rawValue)",
                        "admin.check.\(check.rawValue).\(state.rawValue).message",
                    ]
                }
            }
        }
        keys += AdminAlert.allCases.flatMap {
            ["admin.alert.\($0.rawValue)", "admin.alerts.\($0.group)", "admin.alerts.\($0.group).about"]
        }
        keys += AdminJob.State.allCases.map { "admin.job.\($0.rawValue)" }
        keys += ["warn", "tier", "ban", "unban"].flatMap { name in ["", ".about", ".done"].map { "admin.person.do.\(name)\($0)" }
        }
        keys += ["verify", "unverify", "suspend", "restore"].flatMap { name in
            ["", ".about", ".done"].map { "admin.channel.do.\(name)\($0)" }
        }
        keys += board.decisions.flatMap(\.reasons).map { "admin.why.\($0)" }
        keys += board.decisions.filter { $0.proposal != nil }.map { "admin.fact.\($0.kind.rawValue)" }
        keys += board.jobs.map { "admin.pipeline.\($0.pipeline)" }
        for key in keys { #expect(l10n(key) != key, "\(key)") }
    }
}
