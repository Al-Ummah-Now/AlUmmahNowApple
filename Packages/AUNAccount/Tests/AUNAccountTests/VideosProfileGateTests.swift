import AUNCoreBridge
import Foundation
import Testing

@testable import AUNAccount

@MainActor
@Suite struct VideosProfileGateTests {
    private let account = StudioAccount(
        id: "user:alpha",
        email: "maryam@example.org",
        displayName: "Maryam Siddiqui"
    )

    @Test func missingProfileShowsPromptAndPrefillsNonEmailDisplayName() async {
        let service = FixtureVideosProfileService(initialStatus: .missing)
        let gate = VideosProfileGate(service: service, timezoneProvider: { "America/New_York" })

        await gate.check(account: account)

        #expect(gate.pendingAccount == account)
        #expect(gate.displayName == "Maryam Siddiqui")
        #expect(gate.canSubmit)
        #expect(gate.errorKey == nil)
    }

    @Test func prefillLeavesBlankWhenDisplayNameIsEmailOrMissing() async {
        let emailAsName = StudioAccount(id: "user:email-name", email: "user@example.org", displayName: "user@example.org")
        let noName = StudioAccount(id: "user:no-name", email: "user@example.org", displayName: nil)
        let whitespaceName = StudioAccount(id: "user:space", email: "user@example.org", displayName: "   ")

        #expect(VideosProfileGate.prefillDisplayName(from: emailAsName).isEmpty)
        #expect(VideosProfileGate.prefillDisplayName(from: noName).isEmpty)
        #expect(VideosProfileGate.prefillDisplayName(from: whitespaceName).isEmpty)

        let service = FixtureVideosProfileService(initialStatus: .missing)
        let gate = VideosProfileGate(service: service)
        await gate.check(account: emailAsName)
        #expect(gate.pendingAccount == emailAsName)
        #expect(gate.displayName.isEmpty)
        #expect(!gate.canSubmit)
    }

    @Test func emptyOrWhitespaceDisplayNameIsRejectedWithoutPosting() async {
        let service = FixtureVideosProfileService(initialStatus: .missing)
        let gate = VideosProfileGate(service: service, timezoneProvider: { "UTC" })

        await gate.check(account: account)
        gate.displayName = "   \n  "
        #expect(!gate.canSubmit)

        let submitted = await gate.submit()
        #expect(!submitted)
        #expect(gate.errorKey == VideosProfileGate.requiredErrorKey)
        #expect(gate.pendingAccount == account)
        #expect(await service.createdProfiles.isEmpty)

        // Typing a non-empty name clears the validation error.
        gate.displayName = "Maryam"
        #expect(gate.errorKey == nil)
        #expect(gate.canSubmit)
    }

    @Test func validSubmitCreatesProfileMarksVerifiedAndDismisses() async {
        let service = FixtureVideosProfileService(initialStatus: .missing)
        let gate = VideosProfileGate(service: service, timezoneProvider: { "Asia/Riyadh" })

        await gate.check(account: account)
        gate.displayName = "  مريم صدّيقي  "

        var callbackPayload: (String, String)?
        let submitted = await gate.submit { id, name in
            callbackPayload = (id, name)
        }

        #expect(submitted)
        #expect(gate.pendingAccount == nil)
        #expect(gate.displayName.isEmpty)
        #expect(gate.errorKey == nil)
        #expect(gate.isVerified(account.id))
        #expect(callbackPayload?.0 == account.id)
        #expect(callbackPayload?.1 == "مريم صدّيقي")

        let created = await service.createdProfiles
        #expect(created == [.init(accountID: account.id, displayName: "مريم صدّيقي", timezone: "Asia/Riyadh")])

        // Re-checking the same user in this session does not hit the API again.
        let checksBefore = await service.statusChecks.count
        await gate.check(account: account)
        #expect(await service.statusChecks.count == checksBefore)
        #expect(gate.pendingAccount == nil)
    }

    @Test func existingProfileDoesNotPromptAndRemembersPerUserId() async {
        let second = StudioAccount(id: "user:beta", email: "beta@example.org", displayName: "Beta")
        let service = FixtureVideosProfileService(
            initialStatus: .missing,
            statuses: [account.id: .exists, second.id: .missing]
        )
        let gate = VideosProfileGate(service: service)

        await gate.check(account: account)
        #expect(gate.pendingAccount == nil)
        #expect(gate.isVerified(account.id))

        // Second check for the same user uses the session cache.
        await gate.check(account: account)
        #expect(await service.statusChecks == [account.id])

        // A different user still gets checked.
        await gate.check(account: second)
        #expect(await service.statusChecks == [account.id, second.id])
        #expect(gate.pendingAccount == second)
    }

    @Test(arguments: [
        VideosProfileStatus.refused(Refusal(code: Refusal.banned)),
        VideosProfileStatus.refused(Refusal(code: Refusal.accountPendingDeletion)),
        VideosProfileStatus.unavailable,
    ])
    func refusedAndUnavailableNeverPrompt(_ status: VideosProfileStatus) async {
        let service = FixtureVideosProfileService(initialStatus: status)
        let gate = VideosProfileGate(service: service)

        await gate.check(account: account)

        #expect(gate.pendingAccount == nil)
        #expect(!gate.isVerified(account.id))
    }

    @Test func guestsAndExpiredAccountsNeverPromptOrCallService() async {
        let service = FixtureVideosProfileService(initialStatus: .missing)
        let gate = VideosProfileGate(service: service)

        await gate.check(account: nil)
        #expect(gate.pendingAccount == nil)

        var expired = account
        expired.needsReauth = true
        await gate.check(account: expired)
        #expect(gate.pendingAccount == nil)
        #expect(await service.statusChecks.isEmpty)
    }

    @Test func submitErrorsKeepPromptOpenUnlessAccountRefusedOrSignedOut() async {
        let service = FixtureVideosProfileService(initialStatus: .missing, createError: CoreError.offline)
        let gate = VideosProfileGate(service: service)

        await gate.check(account: account)
        #expect(await !gate.submit())
        #expect(gate.pendingAccount == account)
        #expect(gate.errorKey == "profile.create.error.offline")

        await service.setCreateError(CoreError.http(status: 500))
        #expect(await !gate.submit())
        #expect(gate.pendingAccount == account)
        #expect(gate.errorKey == "profile.create.error.failed")

        await service.setCreateError(CoreError.refused(Refusal(code: Refusal.banned)))
        #expect(await !gate.submit())
        #expect(gate.pendingAccount == nil)
    }

    @Test func viewerSessionLaunchAndSignInCheckVideosProfileAndRespectFixtures() async {
        let viewer = ViewerAccountServices.fixtureViewer
        let missingService = FixtureVideosProfileService(initialStatus: .missing)

        // Launch while signed in -> prompts on 404.
        let launchSession = ViewerSession(
            services: ViewerAccountServices(
                environment: .qa,
                accounts: FixtureAccountService(signedIn: [viewer]),
                videosProfile: missingService
            ),
            authenticator: FixtureWebAuthenticator()
        )
        await launchSession.start()
        #expect(launchSession.profileGate.pendingAccount?.id == viewer.id)

        // Sign out clears any active prompt.
        await launchSession.signOut()
        #expect(launchSession.profileGate.pendingAccount == nil)

        // Post sign-in -> prompts on 404, and creating updates personalName.
        let signInService = FixtureVideosProfileService(initialStatus: .missing)
        let signInSession = ViewerSession(
            services: ViewerAccountServices(
                environment: .qa,
                accounts: FixtureAccountService(firstAccount: StudioAccount(id: "user:new", email: "new@example.org")),
                videosProfile: signInService
            ),
            authenticator: FixtureWebAuthenticator()
        )
        await signInSession.start()
        #expect(signInSession.profileGate.pendingAccount == nil)
        await signInSession.signIn()
        #expect(signInSession.profileGate.pendingAccount?.id == "user:new")
        signInSession.profileGate.displayName = "Omar"
        let created = await signInSession.profileGate.submit { id, name in
            signInSession.didCreateVideosProfile(accountID: id, displayName: name)
        }
        #expect(created)
        #expect(signInSession.personalName == "Omar")

        // UI test fixture mode never prompts.
        let fixtureSession = ViewerSession(
            services: ViewerAccountServices.fixtures(signedIn: true),
            authenticator: FixtureWebAuthenticator()
        )
        await fixtureSession.start()
        #expect(fixtureSession.profileGate.pendingAccount == nil)
    }
}
