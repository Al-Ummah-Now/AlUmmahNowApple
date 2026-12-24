import AUNCoreBridge
import AUNStudio
import Foundation
import Testing

@testable import AUNAdmin

@MainActor
struct AdminPasskeyTests {
    private func session(
        signedIn: Bool = false, passcode: Bool = true, passkey: FixturePasskeyService.Outcome = .success,
        ceremony: FixturePasskeyAuthenticator.Outcome = .success, push: (any PushRegistering)? = nil
    ) -> AdminSession {
        let review = FixtureReviewService(role: .reviewer)
        let account = StudioAccount(id: "fx-reviewer", displayName: "Fixture Reviewer")
        let services = AdminServices(
            accounts: FixtureAccountService(signedIn: signedIn ? [account] : []), review: review, push: push ?? review,
            passkeys: FixturePasskeyService(outcome: passkey))
        return AdminSession(
            services: services, authenticator: FixtureWebAuthenticator(),
            passkeyAuthenticator: FixturePasskeyAuthenticator(outcome: ceremony),
            lock: FixtureDeviceUnlock(passcode: passcode), installID: "install-test-1",
            network: NetworkMonitor(forcedOffline: false))
    }

    @Test func passkeySignInRunsTheStaffCheck() async {
        let session = session()
        await session.start()
        await session.signInWithPasskey()
        #expect(session.phase == .ready)
        #expect(session.stepUpIsFresh)
        #expect(session.passkeyDialog == nil)
    }

    /// Signed in, unlocked, and then told that the account needs a passkey.
    private func atThePasskeyPage(push: (any PushRegistering)? = nil) async -> AdminSession {
        let session = session(signedIn: true, push: push)
        await session.start()
        await session.unlock(reason: "test")
        try? await session.services.push.register(
            installID: "install-test-1", token: "aa", platform: "ios", locale: "en", appVersion: "1")
        session.passkeyIsNeeded()
        #expect(session.phase == .needsPasskey)
        return session
    }

    /// An answer that comes after the app has locked itself must not open it.
    @Test func theLockStaysWhenAPasskeyIsNeeded() async {
        let locked = session(signedIn: true)
        await locked.start()
        locked.passkeyIsNeeded()
        #expect(locked.phase == .locked)
        let signedOut = session()
        await signedOut.start()
        signedOut.passkeyIsNeeded()
        #expect(signedOut.phase == .signedOut)
    }

    @Test func someoneElsesPasskeyReplacesTheAccountBefore() async throws {
        let session = await atThePasskeyPage()
        await session.signInWithPasskey()
        #expect(session.account?.id == "fixture-account-1")
        #expect(session.phase == .ready)
        #expect(try await session.services.accounts.accounts().map(\.id) == ["fixture-account-1"])
        let review = try #require(session.services.push as? FixtureReviewService)
        #expect(await review.registeredInstalls.isEmpty)
    }

    /// Refuses to forget this device.
    private struct Unforgetting: PushRegistering {
        let error: CoreError

        func register(installID: String, token: String, platform: String, locale: String, appVersion: String) {}
        func unregister(installID: String) throws { throw error }
    }

    @Test func alertsThatCannotBeTakenAwayKeepTheOtherOut() async {
        let session = await atThePasskeyPage(push: Unforgetting(error: .offline))
        await session.signInWithPasskey()
        #expect((session.account?.id, session.phase) == ("fx-reviewer", .needsPasskey))
        // A sign-in that has ended cannot do it any more, and must not keep the next person out for ever.
        let ended = await atThePasskeyPage(push: Unforgetting(error: .signInRequired))
        await ended.signInWithPasskey()
        #expect((ended.account?.id, ended.phase) == ("fixture-account-1", .ready))
    }

    @Test func anAccountThatCannotBeSignedOutKeepsTheOtherOut() async throws {
        let session = await atThePasskeyPage()
        let accounts = try #require(session.services.accounts as? FixtureAccountService)
        await accounts.fail(switching: CoreError.http(status: 0))
        await session.signInWithPasskey()
        #expect((session.account?.id, session.phase) == ("fx-reviewer", .needsPasskey))
        #expect(await accounts.accounts().map(\.id) == ["fx-reviewer"])
    }

    @Test func passkeySignInNeedsADevicePasscodeToo() async {
        let session = session(passcode: false)
        await session.start()
        await session.signInWithPasskey()
        #expect(session.phase == .signedOut)
        #expect(session.notice == "admin.signIn.noPasscode")
    }

    @Test func cancelIsSilentAndNoPasskeyOffersAnotherWay() async {
        let cancelled = session(ceremony: .cancel)
        await cancelled.start()
        await cancelled.signInWithPasskey()
        #expect(cancelled.passkeyDialog == nil)
        #expect(cancelled.notice == nil)

        let unknown = session(passkey: .noCredential)
        await unknown.start()
        await unknown.signInWithPasskey()
        #expect(unknown.passkeyDialog?.messageKey == "passkey.noCredential")
        await unknown.perform(.signInAnotherWay(addingAccount: false))
        #expect(unknown.phase == .ready)
    }

    @Test func addingAPasskeySignsInAgainWhenTheSignInIsOld() async {
        let session = session(signedIn: true, passkey: .stepUp)
        await session.start()
        await session.unlock(reason: "test")
        await session.addPasskey()
        #expect(session.passkeyDialog?.action == .signInAgain)
        await session.perform(.signInAgain)
        #expect(session.passkeyDialog == .added)
        #expect(session.stepUpIsFresh)
    }

    @Test func featureOffHidesAddingAPasskeyAndEmailCodeOffersTheWeb() async {
        let off = session(signedIn: true, passkey: .featureOff)
        await off.start()
        await off.addPasskey()
        #expect(!off.canAddPasskey)
        #expect(off.passkeyDialog?.messageKey == "passkey.unavailable")

        let email = session(signedIn: true, passkey: .emailCode)
        await email.start()
        await email.addPasskey()
        #expect(email.canAddPasskey)
        #expect(email.passkeyDialog?.messageKey == "passkey.emailCode")
        if case .openSetupPage = email.passkeyDialog?.action {} else { Issue.record("no setup page offered") }
    }
}
