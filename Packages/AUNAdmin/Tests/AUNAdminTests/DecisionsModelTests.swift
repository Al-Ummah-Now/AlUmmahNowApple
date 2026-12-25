import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

/// Nothing leaves the screen before the server has taken the answer.
@MainActor
struct DecisionsModelTests {
    /// Two reports and no other queue; the next answers are what the test says.
    private actor Server: AdminDecisionServicing {
        var waiting = ["video-1", "video-2"]
        var broken: Set<AdminDecision.Kind> = []
        /// Thrown by the coming answers, one each.
        var refusals: [any Error] = []
        var outcome = AdminDecisionOutcome.done
        /// Answered items stay in the list, as a message does while its reply is on its way.
        var isSlow = false
        private(set) var given: [(String, AdminAnswer, String?)] = []

        func breaks(_ kinds: Set<AdminDecision.Kind>) { broken = kinds }
        func refuses(_ errors: [any Error]) { refusals = errors }
        func answers(_ outcome: AdminDecisionOutcome) { self.outcome = outcome }
        func isSlow(_ slow: Bool) { isSlow = slow }
        func loses(_ ref: String) { waiting.removeAll { $0 == ref } }

        private func item(_ ref: String) -> AdminDecision {
            AdminDecision(
                kind: .reports, ref: ref, title: ref, since: Date(timeIntervalSince1970: ref == "video-1" ? 100 : 50),
                answers: [.takeDown, .leaveUp])
        }

        func list(_ kind: AdminDecision.Kind, _ language: AppLanguage) async throws -> AdminDecisionList {
            if broken.contains(kind) { throw CoreError.http(status: 500) }
            let items = kind == .reports ? waiting.map(item) : []
            return AdminDecisionList(items: items, total: items.count)
        }

        func detail(_ kind: AdminDecision.Kind, _ ref: String, _ language: AppLanguage) async throws -> AdminDecision {
            guard kind == .reports, waiting.contains(ref) else { throw CoreError.notFound }
            return item(ref)
        }

        func video(_ item: AdminDecision) async throws -> [URL] { [] }

        func decide(
            _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
        ) async throws -> AdminDecisionOutcome {
            if !refusals.isEmpty { throw refusals.removeFirst() }
            given.append((item.ref, answer, text))
            if outcome == .done, !isSlow { waiting.removeAll { $0 == item.ref } }
            return outcome
        }
    }

    private let l10n = L10n(.en)
    private let server = Server()

    private func model(
        _ roles: [String] = ["super_admin"], permissions: [String] = [], service: (any AdminDecisionServicing)? = nil
    ) async -> DecisionsModel {
        let model = DecisionsModel(
            service: service ?? server, checks: SampleAdminChecks(), action: ServerAction { _ in },
            access: AdminAccess(StaffProfile(userID: "u", roles: roles, permissions: permissions)), language: .en,
            toasts: ToastCenter(), onFailure: { _ in })
        await model.load()
        return model
    }

    private func message(_ service: SampleAdminDecisions) async throws -> (DecisionsModel, AdminDecision) {
        let model = await model(service: service)
        await model.loadDetail("messages-1")
        return (model, try #require(model.detail("messages-1").value))
    }

    private func first(_ model: DecisionsModel) async throws -> AdminDecision {
        let id = try #require(model.open.first).id
        await model.loadDetail(id)
        return try #require(model.detail(id).value)
    }

    @Test func theLongestWaitComesFirst() async {
        let model = await model()
        #expect(model.open.map(\.ref) == ["video-2", "video-1"])
        #expect((model.count(.reports), model.count(.kids)) == (2, 0))
    }

    @Test func aTakenAnswerLeavesTheList() async throws {
        let model = await model()
        var told: [String] = []
        model.onAnswered = { told.append($0) }
        let item = try await first(model)
        #expect(await model.answer(item, .takeDown, l10n))
        #expect(model.open.map(\.ref) == ["video-1"])
        #expect((model.count(.reports), told, model.action.sending) == (1, ["reports-video-2"], nil))
    }

    @Test func aReplyOnItsWayDoesNotBringTheMessageBack() async throws {
        let model = await model()
        var now = Date(timeIntervalSince1970: 1_000)
        model.now = { now }
        await server.isSlow(true)
        let item = try await first(model)
        #expect(await model.answer(item, .reply, text: "Thank you", l10n))
        await model.load(.reports)
        #expect((model.open.map(\.ref), model.count(.reports)) == (["video-1"], 1))
        // Still there after that time: the reply was not sent, and it is shown again.
        now += DecisionsModel.sending
        await model.load(.reports)
        #expect((model.open.count, model.count(.reports)) == (2, 2))
    }

    @Test func anEmailThatFailedIsSentAgainAndTheMessageShownAsItIsThen() async throws {
        let (model, item) = try await message(SampleAdminDecisions(state: .trouble))
        #expect((item.isUnsent, item.unsent.map(\.email)) == (true, [.reply]))
        var told: [String] = []
        model.onAnswered = { told.append($0) }
        #expect(await model.answer(item, .sendAgain, l10n))
        #expect(model.detail(item.id).value?.isUnsent == false)
        #expect(model.listed(item.id)?.isUnsent == false)
        // Nothing was decided, so its page stays.
        #expect(told.isEmpty)
        #expect(model.open.contains { $0.id == item.id })
    }

    @Test func aReplyThatWasKeptIsNotAskedForTwiceWhenItsEmailFailed() async throws {
        let model = await model()
        let item = try await first(model)
        await server.refuses([AdminRefusal(code: "reply_not_sent"), CoreError.http(status: 500)])
        #expect(await model.answer(item, .reply, text: "Thank you", l10n))
        #expect(model.action.refusal?.key == "admin.refused.reply_not_sent")
        #expect(model.open.count == 2)
        #expect(await !model.answer(item, .reply, text: "Thank you", l10n))
    }

    @Test func anyOtherAnswerIsAsTheServerHasIt() async throws {
        let model = await model()
        await server.isSlow(true)
        let item = try await first(model)
        #expect(await model.answer(item, .leaveUp, l10n))
        await model.load(.reports)
        #expect(model.open.count == 2)
    }

    @Test func aRefusedAnswerChangesNothingAndSaysWhy() async throws {
        let model = await model()
        let item = try await first(model)
        for (error, key) in [
            (CoreError.http(status: 500) as any Error, "failed"), (CoreError.forbidden, "forbidden"),
            (AdminRefusal(code: "different_reviewer"), "different_reviewer"),
        ] {
            await server.refuses([error])
            #expect(await !model.answer(item, .takeDown, l10n))
            #expect(model.action.refusal == .init(id: item.id, key: "admin.refused.\(key)"))
            #expect(model.open.count == 2)
        }
    }

    @Test func aBrokenConnectionIsNotCalledDone() async throws {
        let model = await model()
        let item = try await first(model)
        await server.refuses([CoreError.offline])
        #expect(await !model.answer(item, .leaveUp, l10n))
        #expect(model.action.refusal?.key == "admin.refused.unconfirmed")
        #expect(model.open.count == 2)
    }

    @Test func offlineSendsNothing() async throws {
        let model = await model()
        let item = try await first(model)
        model.action.isOffline = { true }
        #expect(await !model.answer(item, .leaveUp, l10n))
        #expect(model.action.refusal?.key == "admin.refused.offline")
        #expect(await server.given.isEmpty)
    }

    @Test func whatSomebodyElseAnsweredIsReadAgain() async throws {
        let model = await model()
        let item = try await first(model)
        await server.loses("video-2")
        await server.refuses([AdminRefusal(code: "already_closed")])
        #expect(await !model.answer(item, .leaveUp, l10n))
        #expect(model.open.map(\.ref) == ["video-1"])
        #expect(model.detail(item.id).failure == .missing)
    }

    @Test func aNewSignInIsAskedForOnceAndTheAnswerSentAgain() async throws {
        let model = await model()
        let item = try await first(model)
        var asked = 0
        model.action.signInAgain = {
            asked += 1
            return true
        }
        await server.refuses([ReviewError.stepUpRequired])
        #expect(await model.answer(item, .takeDown, l10n))
        #expect(asked == 1)
        #expect(await server.given.count == 1)
    }

    @Test func withoutTheNewSignInNothingHappens() async throws {
        let model = await model()
        let item = try await first(model)
        await server.refuses([ReviewError.stepUpRequired])
        #expect(await !model.answer(item, .takeDown, l10n))
        #expect(model.action.refusal?.key == "admin.refused.signIn")
        #expect(await server.given.isEmpty)
    }

    @Test func whatNeedsASecondPersonStays() async throws {
        let model = await model()
        let item = try await first(model)
        await server.answers(.sentForApproval)
        #expect(await model.answer(item, .takeDown, l10n))
        #expect(model.open.count == 2)
    }

    @Test func aBrokenQueueHidesNoOther() async {
        await server.breaks([.kids])
        let model = await model()
        #expect(model.failed.map(\.kind) == [.kids])
        #expect((model.failure, model.open.count) == (nil, 2))
        model.kind = .kids
        #expect((model.failure, model.open.count) == (.server, 0))
    }

    @Test func aModeratorReadsRequestsButDoesNotAnswerThem() async {
        let model = await model(["moderator"])
        let request = AdminDecision(kind: .access, ref: "1", title: "A", since: nil, answers: [.approve, .decline])
        #expect(model.answers(request).first.isEmpty)
        #expect(model.closed(request) == "admin.closed.readOnly")
        // As the server has it: an admin's permissions do not name this one, the role is enough.
        let admin = await self.model(["admin"])
        #expect(admin.answers(request).first == [.approve, .decline])
        #expect(admin.closed(request) == nil)
    }

    @Test func aCheckIsChangedOnceTheServerSaysSo() async {
        let model = await model()
        #expect(model.state(.videos) == .off)
        await model.set(.videos, .narrow, l10n)
        #expect((model.state(.videos), model.action.refusal) == (.narrow, nil))
    }
}
