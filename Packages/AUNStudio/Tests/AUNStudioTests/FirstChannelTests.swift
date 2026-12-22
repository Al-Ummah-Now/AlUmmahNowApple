import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

@MainActor
struct FirstChannelTests {
    private func empty(_ studio: TermsStudioStub) async throws -> (StudioSession, FirstChannelModel) {
        await studio.channels([])
        let session = await TermsTest.started(studio)
        return (session, try #require(session.firstChannel))
    }

    @Test func onlyExplicitAccessShowsTheFormAndRestrictionsWin() throws {
        let access = CreatorAccess()
        #expect(FirstChannelModel.destination(access, refusal: nil) == .form)
        #expect(FirstChannelModel.destination(access, refusal: Refusal(code: Refusal.banned)) == .suspended)
        #expect(FirstChannelModel.destination(.init(pendingDeletion: true), refusal: nil) == .deletion)
        let invitation = try JSONDecoder().decode(CreatorAccess.self, from: Data("{}".utf8))
        #expect(FirstChannelModel.destination(invitation, refusal: nil) == .invitation)
        let other = try JSONDecoder().decode(CreatorAccess.self, from: Data(#"{"tier":{"channels":true}}"#.utf8))
        #expect(FirstChannelModel.destination(other, refusal: nil) == .unavailable)
    }

    @Test func validatesAndOpensTheCreatedChannelOnce() async throws {
        let studio = TermsStudioStub(.terms(true))
        let (session, model) = try await empty(studio)
        model.rename("  \n")
        #expect(!model.canSubmit)
        let prefix = String(repeating: "س", count: 99)
        model.rename(prefix + "🌙")
        #expect(model.name == prefix)
        model.rename("  قناتي  ")
        await studio.hold(.create)
        let creating = Task { await model.submit(session) }
        await TermsTest.until { await studio.isHolding(.create) }
        #expect(model.creating && !model.canSubmit)
        await model.submit(session)
        await model.refresh(session)
        await studio.release(.create)
        await creating.value
        #expect(await studio.names == ["قناتي"])
        #expect(session.channel?.id == "created")
        #expect(session.firstChannel == nil)
        #expect(session.defaults.string(forKey: StudioSession.channelKey(TermsTest.accountA)) == "created")
    }

    @Test func accessFailureRetryThenInvitationAndRefresh() async throws {
        let studio = TermsStudioStub(.init(canCreateChannel: false))
        await studio.failReads()
        let (session, model) = try await empty(studio)
        #expect(model.step == .failed("studio.error.offline"))
        await studio.answer(.init(canCreateChannel: false))
        await model.refresh(session)
        #expect(model.step == .invitation)
        model.rename("Mine")
        await model.submit(session)
        #expect(await studio.names.isEmpty)
        await model.refresh(session)
        #expect(model.unchanged)
        await studio.channels([StudioChannel(id: "shared", name: "Shared", role: .editor)])
        await model.refresh(session)
        #expect(session.channel?.id == "shared")
    }

    @Test func termsComeFirstAndRepeatedRefusalDoesNotLoop() async throws {
        let studio = TermsStudioStub(.terms(false))
        let (session, model) = try await empty(studio)
        model.rename("Mine")
        await model.submit(session)
        #expect(model.askingTerms)
        #expect(await studio.names.isEmpty)
        model.cancelTerms(session)
        #expect(!model.askingTerms && model.name == "Mine")
        await model.submit(session)
        await studio.failCreation(TermsTest.refusal)
        #expect(await TermsTest.agree(session))
        await model.submit(session, agreed: true)
        #expect(model.message == "studio.first.termsRequired")
        #expect(!model.askingTerms)
        #expect(await studio.names == ["Mine"])
    }

    @Test func retriesKeepTheDraftAndEditingClearsTheError() async throws {
        let studio = TermsStudioStub(.terms(true))
        let (session, model) = try await empty(studio)
        for (error, key) in [
            (CoreError.conflict("taken"), "studio.first.taken"), (.invalid("bad"), "studio.first.invalid"),
            (.notFound, "studio.first.noProfile"), (.offline, "studio.error.offline"),
            (.http(status: 503), "studio.first.failed"),
        ] {
            model.rename("Mine")
            #expect(model.message == nil)
            await studio.failCreation(error)
            await model.submit(session)
            #expect(model.message == key)
            #expect(model.name == "Mine")
        }
        await studio.failCreation(nil)
        await model.submit(session)
        #expect(session.channel?.name == "Mine")
    }

    @Test func restrictionsReplaceTheForm() async throws {
        for (code, step) in [
            (Refusal.banned, FirstChannelModel.Step.suspended), (Refusal.accountPendingDeletion, .deletion),
            (Refusal.uploadsByInvitation, .invitation), (Refusal.channelLimit, .unavailable),
        ] {
            let studio = TermsStudioStub(.terms(true))
            let (session, model) = try await empty(studio)
            await studio.failCreation(.refused(Refusal(code: code)))
            model.rename("Mine")
            await model.submit(session)
            #expect(model.step == step)
            #expect(!model.canSubmit)
        }
    }

    @Test(arguments: [CoreError.offline, .decoding, .conflict("taken")])
    func reconcilesLostReplies(_ error: CoreError) async throws {
        let studio = TermsStudioStub(.terms(true))
        let (session, model) = try await empty(studio)
        await studio.failCreation(error)
        await studio.channels([StudioChannel(id: "one", name: "One"), StudioChannel(id: "two", name: "Mine")])
        model.rename(" mine ")
        await model.submit(session)
        #expect(session.channels.count == 2)
        #expect(session.channel?.id == "two")
    }

    @Test func lateCreationCannotSwitchAccounts() async throws {
        let studio = TermsStudioStub(.terms(true))
        let (session, model) = try await empty(studio)
        model.rename("Mine")
        await studio.hold(.create)
        let task = Task { await model.submit(session) }
        await TermsTest.until { await studio.isHolding(.create) }
        await session.switchAccount(to: TermsTest.accountB.id)
        await studio.release(.create)
        await task.value
        #expect(session.account?.id == TermsTest.accountB.id)
        #expect(session.firstChannel?.name == "")
        #expect(session.channels.isEmpty)
    }
}
