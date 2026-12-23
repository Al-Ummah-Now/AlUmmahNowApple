import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct StudioSessionTests {
    private struct CancellingAuthenticator: WebAuthenticating {
        func authenticate(_ request: SignInRequest) async throws -> URL { throw CoreError.cancelled }
    }

    /// What the system sheet reports when it cannot show the sign-in page, such as a blocked domain.
    private struct BlockedAuthenticator: WebAuthenticating {
        func authenticate(_ request: SignInRequest) async throws -> URL {
            throw URLError(.cannotLoadFromNetwork)
        }
    }

    private func defaults() -> UserDefaults {
        let name = "studio-session-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    private func session(signedIn: Bool = false, authenticator: any WebAuthenticating = FixtureWebAuthenticator())
        -> StudioSession
    {
        StudioSession(services: .fixtures(signedIn: signedIn), authenticator: authenticator, defaults: defaults())
    }

    @Test func expiredSignInPreservesThePickedFileAndAsksToSignIn() async throws {
        var services = StudioServices.fixtures(signedIn: true)
        var expired = FixtureAccountService.creator
        expired.needsReauth = true
        services.accounts = FixtureAccountService(signedIn: [expired])
        let session = StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: defaults())
        await session.start()
        let file = try TermsTest.job().file
        defer { session.composer.discard(of: expired.id) }
        session.composer.add([try #require(PickedVideo.make(file: file, ownsFile: true))])
        let channel = try #require(session.channel)
        let submitted = await session.submitUpload(for: expired.id) {
            session.uploads.enqueue(session.composer.makeJobs(channel: channel, accountID: expired.id, language: .en))
        }
        #expect(!submitted)
        #expect(session.notice?.key == "studio.error.signIn")
        #expect(session.composer.files.first?.file == file)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(session.uploads.jobs.isEmpty)
    }

    @Test(arguments: [UploadJob.State.paused, .failed]) func expiredSignInKeepsRetryableJobsInPlace(_ state: UploadJob.State)
        async throws
    {
        var services = StudioServices.fixtures(signedIn: true)
        var expired = creator
        expired.needsReauth = true
        services.accounts = FixtureAccountService(signedIn: [expired])
        let session = StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: defaults())
        await session.start()
        var job = try TermsTest.job()
        defer { try? FileManager.default.removeItem(at: job.file) }
        job.state = state
        session.uploads.jobs = [job]
        #expect(await !session.resumeUpload(job))
        #expect(session.uploads.job(job.id)?.state == state)
        #expect(session.notice?.key == "studio.error.signIn")
    }

    @Test func startsSignedOutWithoutAccounts() async {
        let session = session()
        await session.start()
        #expect(session.phase == .signedOut)
        #expect(session.channel == nil)
    }

    @Test func signInLoadsAllAccessibleChannelsAndPicksTheMainOne() async {
        let session = session()
        await session.start()
        await session.signIn()
        #expect(session.phase == .signedIn)
        #expect(session.account?.id == FixtureAccountService.creator.id)
        #expect(session.allChannels.count == 3)
        #expect(session.channels.map(\.id) == ["fixture-channel", "fixture-channel-2", "fixture-channel-3"])
        #expect(session.channel?.id == "fixture-channel")
    }

    @Test func aBlockedSignInPageIsAPlainMessageAndNothingElseChanges() async {
        let session = session(authenticator: BlockedAuthenticator())
        await session.start()
        await session.signIn()
        #expect(session.phase == .signedOut)
        #expect(!session.isSigningIn)
        #expect(session.notice != nil)
    }

    @Test func thePickedChannelIsRememberedPerAccount() async {
        let store = defaults()
        let services = StudioServices.fixtures(signedIn: true)
        let first = StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: store)
        await first.start()
        await first.select(FixtureStudioService.channels[1])
        let second = StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: store)
        await second.start()
        #expect(second.channel?.id == "fixture-channel-2")
    }

    @Test func aStudioLinkPicksItsChannelAndSection() async {
        let window = StudioWindowState()
        let session = session(signedIn: true)
        await session.start()
        await window.open(StudioLink(channelID: "fixture-channel-2", section: .analytics), in: session)
        #expect(session.channel?.id == "fixture-channel-2")
        #expect(window.linkedSection == .analytics)
        let serial = window.linkSerial
        window.linkedSection = nil
        #expect(window.linkedSection == nil)

        // A moderator channel is accessible and can be opened directly.
        await window.open(StudioLink(channelID: "fixture-channel-3", section: .home), in: session)
        #expect(session.channel?.id == "fixture-channel-3")
        #expect(window.linkedSection == .home)
        #expect(window.linkSerial == serial + 1)

        // A channel that does not belong to the signed-in account keeps the current one; the section still opens.
        await window.open(StudioLink(channelID: "other-account-channel", section: .content), in: session)
        #expect(session.channel?.id == "fixture-channel-3")
        #expect(window.linkedSection == .content)
        #expect(window.linkSerial == serial + 2)
    }

    @Test func aLinkBeforeTheChannelsLoadAppliesOnceTheyDo() async {
        let window = StudioWindowState()
        let session = session(signedIn: true)
        await window.open(StudioLink(channelID: "fixture-channel-2", section: .content), in: session)
        await session.start()
        #expect(session.channel?.id == "fixture-channel-2")
        #expect(window.linkedSection == .content)
    }

    @Test func linkSectionsMapToTheShells() {
        #if os(iOS)
            #expect(StudioShell.tab(for: .deleted) == .content)
            #expect(StudioShell.tab(for: .analytics) == .analytics)
            #expect(StudioShell.tab(for: .live) == .create)
        #elseif os(macOS)
            #expect(StudioShell.section(for: .deleted) == .deleted)
            #expect(StudioShell.section(for: .home) == .home)
            #expect(StudioShell.section(for: .live) == .live)
        #endif
    }

    @Test func cancellingSignInShowsNoError() async {
        let session = session(authenticator: CancellingAuthenticator())
        await session.start()
        await session.signIn()
        #expect(session.phase == .signedOut)
        #expect(session.notice == nil)
    }

    @Test func addingAndSwitchingAccounts() async {
        let session = session(signedIn: true)
        await session.start()
        await session.signIn(addingAccount: true)
        #expect(session.accounts.count == 2)
        #expect(session.account?.id == "fixture-account-1")
        await session.switchAccount(to: FixtureAccountService.creator.id)
        #expect(session.account?.id == FixtureAccountService.creator.id)
        #expect(session.channel != nil)
    }

    @Test func signingOutTheLastAccountReturnsToSignIn() async {
        let session = session(signedIn: true)
        await session.start()
        await session.signIn(addingAccount: true)
        await session.signOut("fixture-account-1")
        #expect(session.phase == .signedIn)
        #expect(session.account?.id == FixtureAccountService.creator.id)
        await session.signOut(FixtureAccountService.creator.id)
        #expect(session.phase == .signedOut)
        #expect(session.accounts.isEmpty)
        #expect(session.channel == nil)
    }

    @Test func signingOutANonActiveAccountLeavesTheActivePushRegistrationAlone() async {
        let session = session(signedIn: true)
        var unregistered: [String] = []
        session.onBeforeSignOut = { id, _ in unregistered.append(id) }
        await session.start()
        await session.signIn(addingAccount: true)
        #expect(session.account?.id == "fixture-account-1")
        await session.signOut(FixtureAccountService.creator.id)
        #expect(unregistered.isEmpty)
        #expect(session.account?.id == "fixture-account-1")
        await session.signOut("fixture-account-1")
        #expect(unregistered == ["fixture-account-1"])
    }

    @Test func videosProfileCheckPromptsOn404AndSkipsFixturesAndRefusals() async {
        // Launch while signed in with missing profile prompts.
        var launchServices = StudioServices.fixtures(signedIn: true)
        launchServices.videosProfile = FixtureVideosProfileService(initialStatus: .missing)
        let launchSession = StudioSession(
            services: launchServices, authenticator: FixtureWebAuthenticator(), defaults: defaults())
        await launchSession.start()
        #expect(launchSession.profileGate.pendingAccount?.id == FixtureAccountService.creator.id)

        // Submitting updates account display name and dismisses.
        launchSession.profileGate.displayName = "Studio Creator"
        let created = await launchSession.profileGate.submit { id, name in
            await launchSession.didCreateVideosProfile(accountID: id, displayName: name)
        }
        #expect(created)
        #expect(launchSession.profileGate.pendingAccount == nil)
        #expect(launchSession.account?.displayName == "Studio Creator")

        // Post sign-in with missing profile prompts.
        var signInServices = StudioServices.fixtures(signedIn: false)
        signInServices.videosProfile = FixtureVideosProfileService(initialStatus: .missing)
        let signInSession = StudioSession(
            services: signInServices, authenticator: FixtureWebAuthenticator(), defaults: defaults())
        await signInSession.start()
        #expect(signInSession.profileGate.pendingAccount == nil)
        await signInSession.signIn()
        #expect(signInSession.profileGate.pendingAccount?.id == FixtureAccountService.creator.id)

        // Refused (banned / pending deletion) and default fixtures never prompt.
        for status in [
            VideosProfileStatus.exists,
            .refused(Refusal(code: Refusal.banned)),
            .refused(Refusal(code: Refusal.accountPendingDeletion)),
            .unavailable,
        ] {
            var services = StudioServices.fixtures(signedIn: true)
            services.videosProfile = FixtureVideosProfileService(initialStatus: status)
            let session = StudioSession(services: services, authenticator: FixtureWebAuthenticator(), defaults: defaults())
            await session.start()
            #expect(session.profileGate.pendingAccount == nil)
        }

        let fixtureSession = session(signedIn: true)
        await fixtureSession.start()
        #expect(fixtureSession.profileGate.pendingAccount == nil)
    }
}

extension StudioSession {
    /// Each test gets an isolated app queue unless it explicitly builds a shared-window fixture.
    convenience init(
        services: StudioServices, authenticator: any WebAuthenticating,
        passkeyAuthenticator: any PasskeyAuthenticating = SystemPasskeyAuthenticator(),
        defaults: UserDefaults = .standard
    ) {
        self.init(
            services: services, uploads: UploadQueue(services: services, defaults: defaults),
            authenticator: authenticator, passkeyAuthenticator: passkeyAuthenticator, defaults: defaults)
    }
}
