import AUNCoreBridge
import Foundation
import Testing

@testable import AUNAccount

@MainActor
struct ViewerSessionTests {
    private struct CancellingAuthenticator: WebAuthenticating {
        func authenticate(_ request: SignInRequest) async throws -> URL { throw CoreError.cancelled }
    }

    private struct FailingAuthenticator: WebAuthenticating {
        func authenticate(_ request: SignInRequest) async throws -> URL { throw CoreError.offline }
    }

    private let viewer = ViewerAccountServices.fixtureViewer

    private func session(
        accounts: FixtureAccountService = FixtureAccountService(firstAccount: ViewerAccountServices.fixtureViewer),
        records: MemoryDeletionRecords = MemoryDeletionRecords(),
        authenticator: any WebAuthenticating = FixtureWebAuthenticator()
    ) -> ViewerSession {
        ViewerSession(
            services: ViewerAccountServices(
                environment: .qa, accounts: accounts, deletion: FixtureDeletionService(), deletionRecords: records),
            authenticator: authenticator)
    }

    @Test func channelChoiceSurvivesSessionRestartAndRevocationRestoresPersonal() async throws {
        var services = ViewerAccountServices.fixtures(signedIn: true)
        let session = ViewerSession(services: services, authenticator: FixtureWebAuthenticator())
        await session.start()
        let channel = try #require(session.channels.first)
        await session.actAs(channel)
        let restored = ViewerSession(services: services, authenticator: FixtureWebAuthenticator())
        await restored.start()
        #expect(restored.actingChannel?.id == channel.id)
        #expect(try await restored.auth.viewerCredentials().channelID == channel.id)
        services.managedChannels = { _ in [] }
        let revoked = ViewerSession(services: services, authenticator: FixtureWebAuthenticator())
        await revoked.start()
        #expect(revoked.identityKey == "user:" + viewer.id)
        #expect(try await revoked.auth.viewerCredentials().channelID == nil)
    }

    @Test func startsSignedOutWithNoAccount() async throws {
        let session = session()
        #expect(session.phase == .loading)
        await session.start()
        #expect(session.phase == .signedOut)
        #expect(session.account == nil)
        #expect(try await session.auth.accessToken() == nil)
    }

    @Test func startsSignedInWithTheAccountThisDeviceHolds() async throws {
        let session = session(accounts: FixtureAccountService(signedIn: [viewer]))
        await session.start()
        #expect(session.phase == .signedIn)
        #expect(session.account?.id == viewer.id)
        #expect(try await session.auth.accessToken() != nil)
        #expect(try await session.auth.currentUserID() == viewer.id)
    }

    @Test func signingInMakesTheAccountActiveAndMovesTheGeneration() async throws {
        let session = session()
        await session.start()
        let before = session.generation
        await session.signIn()
        #expect(session.phase == .signedIn)
        #expect(session.account?.id == viewer.id)
        #expect(session.generation > before)
        #expect(session.notice == nil)
        #expect(!session.isSigningIn)
        #expect(try await session.auth.accessToken() != nil)
    }

    @Test func aCancelledSignInSaysNothing() async {
        let session = session(authenticator: CancellingAuthenticator())
        await session.start()
        await session.signIn()
        #expect(session.phase == .signedOut)
        #expect(session.notice == nil)
    }

    @Test func aFailedSignInSaysSo() async {
        let session = session(authenticator: FailingAuthenticator())
        await session.start()
        await session.signIn()
        #expect(session.phase == .signedOut)
        #expect(session.notice == "viewer.account.signInFailed")
    }

    @Test func oneAccountAsOnTheWeb() async throws {
        let stale = StudioAccount(id: "stale", email: "old@example.org")
        let accounts = FixtureAccountService(signedIn: [stale], firstAccount: viewer)
        let session = session(accounts: accounts)
        await session.start()
        await session.signIn()
        #expect(try await accounts.accounts().map(\.id) == [session.account?.id])
    }

    @Test func signingOutUnregistersFirstThenRevokes() async throws {
        let accounts = FixtureAccountService(signedIn: [viewer])
        let session = session(accounts: accounts)
        await session.start()
        var tokenSeen: String?
        session.onBeforeSignOut = { token in tokenSeen = token }
        await session.signOut()
        #expect(tokenSeen != nil)
        #expect(session.phase == .signedOut)
        #expect(session.account == nil)
        #expect(try await accounts.accounts().isEmpty)
        #expect(try await session.auth.accessToken() == nil)
    }

    @Test func aRefusedSessionShowsSignedOut() async throws {
        let accounts = FixtureAccountService(signedIn: [viewer])
        let session = session(accounts: accounts)
        await session.start()
        await session.sessionEnded()
        #expect(session.phase == .signedOut)
        #expect(session.notice == "viewer.account.sessionEnded")
    }

    /// The app shows signed out, but this is not a person without an account: no ads until the next sign-in.
    @Test func aSignInThatEndedIsNotAGuest() async throws {
        let name = "AUNEndedSignIn.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func start(_ signedIn: [StudioAccount]) async -> ViewerSession {
            let session = ViewerSession(
                services: ViewerAccountServices(
                    environment: .qa, accounts: FixtureAccountService(signedIn: signedIn), deletion: FixtureDeletionService()),
                authenticator: FixtureWebAuthenticator(), endedSignIn: EndedSignIn(defaults: defaults))
            await session.start()
            return session
        }
        #expect(await start([]).auth.standing() == .guest)
        let session = await start([viewer])
        await session.sessionEnded()
        #expect(session.phase == .signedOut)
        #expect(await session.auth.standing() == .noToken)
        // Also after the app was closed.
        let next = await start([])
        #expect(await next.auth.standing() == .noToken)
        await next.signIn()
        #expect(next.isSignedIn)
        await next.signOut()
        #expect(await next.auth.standing() == .guest)
    }

    @Test func deletingTheAccountSignsOutAndSaysSo() async throws {
        let records = MemoryDeletionRecords()
        let accounts = FixtureAccountService(signedIn: [viewer])
        let session = session(accounts: accounts, records: records)
        await session.start()
        let model = DeleteAccountModel(account: viewer, session: session)
        #expect(!model.canAct(typed: "DEL"))
        #expect(model.canAct(typed: "حذف"))
        await model.act()
        #expect(model.end == .deleted)
        #expect(session.phase == .signedOut)
        #expect(session.notice == "viewer.account.deleted")
        #expect(try records.all().isEmpty)
        #expect(try await accounts.accounts().isEmpty)
        #expect(!session.isDeletingAccount)
    }

    @Test func anOldSignInAsksForAFreshOneBeforeAnythingIsErased() async throws {
        let accounts = FixtureAccountService(signedIn: [viewer], signedInAt: Date(timeIntervalSinceNow: -3600))
        let session = session(accounts: accounts)
        await session.start()
        let model = DeleteAccountModel(account: viewer, session: session)
        await model.act()
        #expect(model.action == .signIn)
        #expect(session.phase == .signedIn)
        await model.act()
        #expect(model.action == .delete)
        #expect(model.message == "studio.deleteAccount.signedInAgain")
        #expect(await accounts.stepUpCount == 1)
        await model.act()
        #expect(model.end == .deleted)
        #expect(session.phase == .signedOut)
    }

    @Test func aViewerOwnsNoChannelsInTheDialog() {
        #expect(session().ownedChannelCount == 0)
    }

    @Test func authSessionAnswersNilWhenTheRefreshTokenIsRefused() async throws {
        let accounts = FixtureAccountService(signedIn: [viewer])
        await accounts.revoke()
        let auth = AccountAuthSession(accounts: accounts)
        #expect(try await auth.accessToken() == nil)
        #expect(try await auth.currentUserID() == nil)
    }
}
