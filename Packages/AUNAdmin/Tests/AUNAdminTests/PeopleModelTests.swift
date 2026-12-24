import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

/// Users and channels are found on the server, and changed only once it has said yes.
@MainActor
struct PeopleModelTests {
    /// The sample's people; the coming changes are refused, or wait for approval, as the test says.
    private actor Server: AdminPeopleServicing {
        struct Sent: Equatable {
            let action: AdminAccountAction
            let id: String
            let choice: String?
            let text: String?
            let email: AppLanguage
        }

        private let sample = SampleAdminPeople()
        private(set) var sent: [Sent] = []
        private(set) var searches: [String] = []
        private var refusals: [any Error] = []
        private var searchFails = false
        private var outcome = AdminDecisionOutcome.done

        func refuses(_ errors: [any Error]) { refusals = errors }
        func failsSearches() { searchFails = true }
        func waitsForApproval() { outcome = .sentForApproval }

        func people(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminPerson> {
            searches.append(text)
            if searchFails { throw CoreError.offline }
            return try await sample.people(text, language)
        }

        func channels(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminChannel> {
            try await sample.channels(text, language)
        }

        func person(_ id: String, _ language: AppLanguage) async throws -> AdminPerson { try await sample.person(id, language) }
        func channel(_ id: String, _ language: AppLanguage) async throws -> AdminChannel {
            try await sample.channel(id, language)
        }
        func tiers(_ language: AppLanguage) async throws -> [AdminChoice] { try await sample.tiers(language) }

        func change(
            _ action: AdminAccountAction, _ id: String, choice: String?, text: String?, email: AppLanguage
        ) async throws -> AdminDecisionOutcome {
            sent.append(Sent(action: action, id: id, choice: choice, text: text, email: email))
            if !refusals.isEmpty { throw refusals.removeFirst() }
            guard outcome == .done else { return outcome }
            return try await sample.change(action, id, choice: choice, text: text, email: email)
        }
    }

    private let l10n = L10n(.en)
    private let server = Server()
    private let toasts = ToastCenter()

    private func model(_ roles: [String] = ["admin"]) -> PeopleModel {
        PeopleModel(
            service: server, action: ServerAction { _ in },
            access: AdminAccess(StaffProfile(userID: "u", roles: roles, permissions: [])), language: .ar, toasts: toasts,
            onFailure: { _ in })
    }

    private func opened(_ id: String, in model: PeopleModel) async throws -> AdminPerson {
        await model.loadPerson(id)
        return try #require(model.person(id).value)
    }

    @Test func theServerSearches() async {
        let model = model()
        await model.find("", channels: false)
        await model.find("bilal", channels: false)
        #expect(await server.searches == ["", "bilal"])
        #expect(model.people.value?.items.map(\.id) == ["p-4"])
        #expect(model.hasFound("bilal", channels: false) && !model.hasFound("", channels: false))
        #expect(!model.hasFound("bilal", channels: true), "channels were not looked for")
    }

    @Test func aFailedSearchNeverShowsTheOneBefore() async {
        let model = model()
        await model.find("", channels: false)
        await server.failsSearches()
        await model.find("", channels: false)
        #expect(model.people.value != nil, "the same question keeps its answer")
        await model.find("bilal", channels: false)
        #expect((model.people.value == nil, model.people.failure) == (true, .offline))
    }

    @Test func aReviewerDoesNotSearchPeople() async {
        let model = model(["reviewer"])
        await model.find("", channels: false)
        #expect(await server.searches.isEmpty)
    }

    @Test func aBanCountsOnceTheServerHasTakenIt() async throws {
        let model = model()
        await model.find("", channels: false)
        let person = try await opened("p-1", in: model)
        await server.refuses([AdminRefusal(code: "forbidden")])
        #expect(await !model.change(.ban, of: AccountTarget(person), choice: nil, text: nil, l10n))
        #expect(model.person("p-1").value?.isBanned == false)
        #expect(model.action.refusal == .init(id: "p-1", key: "admin.refused.forbidden"))
        #expect(toasts.toast == nil, "nothing is called done")

        #expect(await model.change(.ban, of: AccountTarget(person), choice: nil, text: "Spam", l10n))
        #expect(model.person("p-1").value?.isBanned == true)
        #expect(model.people.value?.items.first { $0.id == "p-1" }?.isBanned == true, "the list says so too")
        #expect(await server.sent.last?.text == "Spam")
        #expect(toasts.toast != nil)
    }

    @Test func aTierThatNeedsApprovalIsNotCalledChanged() async throws {
        let model = model()
        await server.waitsForApproval()
        let person = try await opened("p-1", in: model)
        #expect(await model.change(.tier, of: AccountTarget(person), choice: "creator", text: nil, l10n))
        #expect(model.person("p-1").value?.tierID == "member")
        #expect(toasts.toast?.text == l10n("admin.answer.sentForApproval", person.name))
    }

    /// Theirs is not known here, so the app's own goes along.
    @Test func aWarningNamesItsReasonAndItsLanguage() async throws {
        let model = model()
        let person = try await opened("p-2", in: model)
        #expect(await model.change(.warn, of: AccountTarget(person), choice: "spam", text: nil, l10n))
        #expect(await server.sent == [.init(action: .warn, id: "p-2", choice: "spam", text: nil, email: .ar)])
        #expect(model.person("p-2").value?.warnings == 2)
    }

    @Test func aChannelIsSuspendedAndBroughtBack() async throws {
        let model = model()
        await model.loadChannel("ch-2")
        let channel = try #require(model.channel("ch-2").value)
        #expect(model.actions(channel) == [.verify, .suspend])
        #expect(await model.change(.suspend, of: AccountTarget(channel), choice: nil, text: nil, l10n))
        let suspended = try #require(model.channel("ch-2").value)
        #expect(model.actions(suspended) == [.verify, .restore])
    }

    @Test func aModeratorMayOnlyWarn() async throws {
        let model = model(["moderator"])
        let person = try await opened("p-1", in: model)
        await model.loadChannel("ch-1")
        #expect(model.actions(person) == [.warn])
        #expect(model.actions(try #require(model.channel("ch-1").value)).isEmpty)
    }

    @Test func someoneWhoIsGoneIsNotAFault() async {
        let model = model()
        await model.loadPerson("nobody")
        #expect(model.person("nobody").failure == .missing)
    }

    /// Every sheet has its words in both languages.
    @Test func everyActionHasItsWords() {
        for l10n in [L10n(.en), L10n(.ar)] {
            var keys = AdminAccountAction.warningReasons.map { "admin.why.reports.\($0)" }
            keys += AdminAccountAction.labelKinds.map { "admin.channel.kind.\($0)" }
            keys += AppLanguage.allCases.map { "admin.person.warnEmail.\($0.rawValue)" }
            for action in AdminAccountAction.allCases {
                let isChannel = [.verify, .unverify, .suspend, .restore].contains(action)
                let start = "admin.\(isChannel ? "channel" : "person").do.\(action.rawValue)"
                keys += [start, start + ".about", start + ".done"]
                if action.text != .nothing { keys.append(AccountSheet.readerKey(action)) }
            }
            #expect(keys.filter { l10n.found($0) == nil } == [])
        }
    }
}
