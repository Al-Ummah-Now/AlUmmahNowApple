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
        let review = FixtureReviewService(role: role)
        let services = AdminServices(
            accounts: FixtureAccountService(), review: review, push: review, figures: SampleAdminFigures(state: state),
            decisions: SampleAdminDecisions(state: state), checks: SampleAdminChecks(),
            work: SampleAdminWork(state: state))
        let model = BoardModel(
            services: services, language: .en,
            profile: try await profile(role), toasts: ToastCenter())
        await model.loadOverview()
        await model.decisions.load()
        await model.work.loadCauses()
        await model.work.loadJobs()
        return model
    }

    @Test func anAdminSeesEverySection() async throws {
        #expect(try await model().access.sections == AdminSection.allCases)
    }

    @Test func aReviewerSeesTheReviewQueuesOnly() async throws {
        let model = try await model(.reviewer)
        #expect(model.access.sections == [.decisions, .settings])
        #expect(model.access.kinds == [.videos, .kids])
        // The server keeps change requests from moderators.
        #expect(!(try await self.model(.moderator).access.kinds.contains(.approvals)))
        #expect(Set(model.decisions.open.map(\.kind)) == [.kids])
        model.open(.figure(.costs))
        #expect(model.section == .decisions)
    }

    @Test func overdueComesFirst() async throws {
        let model = try await model()
        #expect(model.decisions.open.first?.isLate() == true)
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
        let cause = try #require(
            try await model().work.causes.value?.causes.first { $0.retryable > 0 && $0.retryable < $0.count })
        #expect(plain(cause.state(L10n(.en))) == "5 items stopped · 3 can be tried again")
        #expect(plain(cause.retryTitle(L10n(.en))) == "Retry 3")
        #expect(plain(cause.retryTitle(L10n(.ar))) == "إعادة ٣")
        let whole = try #require(
            try await model().work.causes.value?.causes.first { $0.retryable > 1 && $0.retryable == $0.count })
        #expect(whole.retryTitle(L10n(.en)).hasPrefix("Retry all"))
        #expect(!whole.state(L10n(.en)).contains("tried again"))
    }

    /// The number on a tile is the number of items on the page it opens.
    @Test func everyCountMatchesItsPage() async throws {
        for state in [AdminSampleBoard.State.usual, .trouble] {
            let model = try await model(.admin, state)
            let counted = Dictionary(
                uniqueKeysWithValues: (model.overview.value?.waiting.value ?? []).map { ($0.kind, $0.count) })
            for (kind, count) in counted {
                if let decision = kind.decision { #expect(model.decisions.count(decision) == count, "\(kind)") }
            }
            #expect(counted[.errors] == model.work.causes.value?.total)
            #expect(counted[.jobs] == model.work.jobs.value?.failed)
        }
    }

    @Test func aDateNamesItsMonth() {
        let date = Date(timeIntervalSince1970: 1_786_435_200)
        #expect(Figures.dayAndTime(date, .en).contains("Aug"))
        let arabic = Figures.dayAndTime(date, .ar)
        #expect(arabic.contains("أغسطس ٢٠٢٦") && !arabic.contains("/"))
    }

    /// A screenshot is recorded with the review it shows, and with none on any other page.
    @Test func aCaptureKnowsTheOpenReview() async throws {
        let model = try await model()
        #expect(model.openReviewID == nil)
        model.open(.item("decision", "videos-v-123"))
        #expect(model.openReviewID == "v-123")
        model.open(.item("decision", "reports-r1"))
        #expect(model.openReviewID == nil)
        model.open(.section(.overview))
        #expect(model.openReviewID == nil)
    }

    /// Two videos wait; the samples have none, because their check is off.
    private struct Videos: AdminDecisionServicing {
        private let sample = SampleAdminDecisions()

        func list(_ kind: AdminDecision.Kind, _ language: AppLanguage) async throws -> AdminDecisionList {
            guard kind == .videos else { return try await sample.list(kind, language) }
            let items = ["one", "two"].map { AdminDecision(kind: .videos, ref: $0, title: $0, since: .now, answers: []) }
            return AdminDecisionList(items: items, total: items.count)
        }

        func detail(_ kind: AdminDecision.Kind, _ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
            AdminDecision(kind: kind, ref: ref, title: ref, since: .now, answers: [])
        }

        func video(_ item: AdminDecision) async throws -> [URL] { [] }

        func decide(
            _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
        ) async throws -> AdminDecisionOutcome { throw CoreError.forbidden }
    }

    /// On a wide screen the item lies beside the list, chosen or not.
    @Test func aCaptureKnowsTheReviewBesideTheList() async throws {
        let review = FixtureReviewService(role: .admin)
        let model = BoardModel(
            services: AdminServices(accounts: FixtureAccountService(), review: review, push: review, decisions: Videos()),
            language: .en, profile: try await profile(.admin), toasts: ToastCenter())
        await model.decisions.load()
        model.decisions.kind = .videos
        model.open(.section(.decisions))
        #expect(model.openReviewID == nil)
        model.isWide = true
        #expect(model.openReviewID == "one")
        model.decisions.picked = "videos-two"
        #expect(model.openReviewID == "two")
        model.open(.section(.errors))
        #expect(model.openReviewID == nil)
    }

    @Test func badgesCountToNinetyNine() {
        #expect(DisplayFormat.badgeCap(0, upTo: 99, .en) == nil)
        #expect(DisplayFormat.badgeCap(15, upTo: 99, .en) == "15")
        #expect(DisplayFormat.badgeCap(99, upTo: 99, .ar) == "٩٩")
        #expect(DisplayFormat.badgeCap(120, upTo: 99, .en) == "99+")
        #expect(DisplayFormat.badgeCap9(12, .ar) == "٩+")
    }

    @Test func everyWidgetOpensAPage() throws {
        for kind in AdminWidgetKind.allCases { #expect(AdminPage(path: kind.path) != nil, "\(kind)") }
        #expect(AdminPage(path: "decisions/kids") == .decisions(.kids))
        #expect(AdminPage(path: "costs") == .figure(.costs))
        #expect(AdminPage(path: "somewhere") == nil)
        #expect(AdminPage(path: "decision/../me") == nil)
        #expect(AdminPage(path: "job/transcode:1") == .item("job", "transcode:1"))
        #expect(AdminPage(path: "job/a/b") == nil)
    }

    /// Texts whose keys are put together at run time.
    @Test(arguments: AppLanguage.allCases) func everyKeyHasWords(_ language: AppLanguage) {
        let l10n = L10n(language)
        var keys = AdminSection.allCases.map(\.titleKey) + AdminFigure.allCases.map(\.titleKey)
        keys += AdminWaiting.Kind.allCases.map(\.titleKey)
        for kind in AdminDecision.Kind.allCases {
            keys += [kind.titleKey, "admin.evidence.\(kind.rawValue)"]
        }
        for answer in AdminAnswer.allCases {
            keys += ["admin.answer.\(answer.rawValue)", "admin.answer.\(answer.rawValue).done"]
        }
        keys += ["admin.unsent"] + AdminDecision.Unsent.Email.allCases.map { "admin.unsent.\($0.rawValue)" }
        let items = AdminSampleBoard.decisions(language)
        for item in items {
            for answer in item.answers + item.moreAnswers where answer.isAskedAgain(item) || item.needs(answer) != .nothing {
                keys.append("admin.answer.\(answer.rawValue).ask")
                switch item.needs(answer) {
                case .text: keys.append("admin.answer.\(answer.rawValue).text")
                case .textOrNothing: keys.append("admin.answer.\(answer.rawValue).optional")
                case .nothing, .choice: break
                }
            }
        }
        keys += items.flatMap(\.reasons).map { "admin.why.\($0)" } + items.compactMap(\.what).map { "admin.item.\($0)" }
        keys += items.filter { $0.proposal != nil }.map { "admin.fact.\($0.kind.rawValue)" }
        keys += (AdminRefusal.known + ["failed", "offline", "unconfirmed", "signIn", "forbidden", "gone"]).map {
            "admin.refused.\($0)"
        }
        for (check, states) in [AdminCheck.Kind.videos, .kids].map({ ($0, AdminCheck(kind: $0, state: .on).states) })
            + [(.text, [.off, .recording, .on])]
        {
            keys += ["admin.checks.\(check.rawValue)", "admin.checks.\(check.rawValue).about"]
            for state in states {
                keys += ["admin.checks.\(check.rawValue).\(state.rawValue)", "admin.checks.state.\(state.rawValue)"]
                if state == .off || state == .recording {
                    keys += [
                        "admin.check.\(check.rawValue).\(state.rawValue)",
                        "admin.check.\(check.rawValue).\(state.rawValue).message",
                    ]
                }
            }
        }
        keys += AdminAlert.allCases.flatMap {
            ["admin.alert.\($0.rawValue)"]
        }
        keys += AdminPushAlert.allCases.map { "admin.alert.push.\($0.rawValue)" } + ["admin.alerts.device.switch"]
        keys += ["device", "app", "email", "costs"].flatMap { ["admin.alerts.\($0)", "admin.alerts.\($0).about"] }
        keys += AdminJob.State.allCases.map { "admin.job.\($0.rawValue)" }
        keys += ["warn", "tier", "ban", "unban"].flatMap { name in ["", ".about", ".done"].map { "admin.person.do.\(name)\($0)" }
        }
        keys += ["verify", "unverify", "suspend", "restore"].flatMap { name in
            ["", ".about", ".done"].map { "admin.channel.do.\(name)\($0)" }
        }
        keys += AdminJob.Action.allCases.flatMap { action in
            ["asked", "rejected", "lost"].map { "admin.job.\($0).\(action.rawValue)" }
        }
        keys += ["permission", "unsupported", "erasure", "pipeline_off", "actions_off", "pending"].map { "admin.job.why.\($0)" }
        keys += AdminCause.titles.map { "admin.causeTitle.\($0.1)" } + AdminCause.shapes.map { "admin.causeReason.\($0.1)" }
        for key in keys { #expect(!l10n(key).hasPrefix("⟦"), "\(key)") }
    }
}
