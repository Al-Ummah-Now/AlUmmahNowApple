import AUNCoreBridge
import AUNDesign
import AUNStudio
import Foundation
import Testing

@testable import AUNAdmin

/// A clock the tests move by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

@MainActor
struct AdminSessionTests {
    let clock = TestClock()

    func session(role: FixtureReviewService.Role = .reviewer, signedIn: Bool = true, passcode: Bool = true) -> AdminSession {
        let review = FixtureReviewService(role: role)
        let account = StudioAccount(id: "fx-reviewer", displayName: "Yusuf Haddad")
        let services = AdminServices(
            accounts: FixtureAccountService(signedIn: signedIn ? [account] : []), review: review, push: review)
        let clock = clock
        return AdminSession(
            services: services, authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(passcode: passcode),
            installID: "install-test-1", network: NetworkMonitor(forcedOffline: false), now: { clock.now })
    }

    @Test func opensLockedAndUnlocksIntoTheQueue() async {
        let session = session()
        await session.start()
        #expect(session.phase == .locked)
        await session.unlock(reason: "test")
        #expect(session.phase == .ready)
        #expect(session.profile?.isReviewer == true)
        #expect(session.isSenior == false)
    }

    /// The queue is loaded before the shell shows, so its first frame has rows instead of a spinner and a second
    /// main-thread round trip (seconds on a busy CI simulator).
    @Test func theQueueIsLoadedBeforeTheShellShows() async {
        let session = session()
        await session.start()
        await session.unlock(reason: "test")
        #expect(session.phase == .ready)
        #expect(session.queue?.items.first?.id == "fx-nsfw")
        await session.signOut()
        #expect(session.queue == nil)
    }

    @Test func someoneWithoutAStaffRoleIsTurnedAway() async {
        let session = session(role: .viewer)
        await session.start()
        await session.unlock(reason: "test")
        #expect(session.phase == .notStaff)
    }

    @Test func noPasscodeMeansNoSignIn() async {
        let session = session(signedIn: false, passcode: false)
        await session.start()
        #expect(session.phase == .signedOut)
        await session.signIn()
        #expect(session.phase == .signedOut)
        #expect(session.notice == "admin.signIn.noPasscode")
    }

    @Test func locksAgainOnlyAfterFiveMinutesInTheBackground() async {
        let session = session()
        await session.start()
        await session.unlock(reason: "test")
        session.enteredBackground()
        clock.advance(4 * 60)
        session.becameActive()
        #expect(session.phase == .ready)
        session.enteredBackground()
        clock.advance(5 * 60 + 1)
        session.becameActive()
        #expect(session.phase == .locked)
    }

    @Test func aSignInCountsAsRecentForFifteenMinutes() async {
        let session = session(signedIn: false)
        await session.start()
        await session.signIn()
        #expect(session.phase == .ready)
        #expect(session.stepUpIsFresh)
        clock.advance(15 * 60 + 1)
        #expect(!session.stepUpIsFresh)
        #expect(await session.requireRecentSignIn())
        #expect(session.stepUpIsFresh)
    }

    @Test func signOutRemovesThePushDevice() async throws {
        let review = FixtureReviewService()
        try await review.register(installID: "install-test-1", token: "ab", platform: "ios", locale: "en", appVersion: "1")
        let account = StudioAccount(id: "fx-reviewer")
        let session = AdminSession(
            services: AdminServices(accounts: FixtureAccountService(signedIn: [account]), review: review, push: review),
            authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(), installID: "install-test-1",
            network: NetworkMonitor(forcedOffline: false))
        await session.start()
        await session.signOut()
        #expect(session.phase == .signedOut)
        #expect(await review.registeredInstalls.isEmpty)
    }
}

@MainActor
struct QueueModelTests {
    @Test func actionNeededIsByDeadlineThenRiskAndSeniorsSeeEscalationsFirst() {
        let now = Date()
        let a = ReviewItem(id: "a", subjectID: "1", risk: 0.2, slaDueAt: now.addingTimeInterval(600))
        let b = ReviewItem(id: "b", subjectID: "2", risk: 0.9, slaDueAt: now.addingTimeInterval(600))
        let c = ReviewItem(id: "c", subjectID: "3", risk: 0.1, slaDueAt: now.addingTimeInterval(60))
        let e = ReviewItem(id: "e", subjectID: "4", risk: 0.1, escalate: true, slaDueAt: now.addingTimeInterval(900))
        #expect(QueueModel.sorted([a, b, c, e], tab: .actionNeeded, senior: false).map(\.id) == ["c", "b", "a", "e"])
        #expect(QueueModel.sorted([a, b, c, e], tab: .actionNeeded, senior: true).map(\.id) == ["e", "c", "b", "a"])
    }

    @Test func searchSuggestionsOpenWithResultsAndNarrow() async {
        let model = QueueModel(service: FixtureReviewService(), senior: false)
        await model.load()
        #expect(!model.suggestions(for: "").isEmpty)
        #expect(model.suggestions(for: "hope") == ["Hope Relief"])
    }

    @Test func offlineKeepsTheTextOnlyList() async {
        let service = FixtureReviewService()
        let model = QueueModel(service: service, senior: false)
        await model.load()
        let count = model.items.count
        await service.setOffline(true)
        await model.load()
        #expect(model.isOffline)
        #expect(model.items.count == count)
    }
}

@MainActor
struct ReviewModelTests {
    let clock = TestClock()

    func make(
        _ id: String, offline: Bool = false, role: FixtureReviewService.Role = .reviewer,
        onUnavailable: @escaping (String) -> Void = { _ in }
    )
        -> (ReviewModel, ToastCenter, FixtureReviewService, Box)
    {
        let review = FixtureReviewService(role: role)
        let account = StudioAccount(id: "fx-reviewer")
        let session = AdminSession(
            services: AdminServices(accounts: FixtureAccountService(signedIn: [account]), review: review, push: review),
            authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(), installID: "install-test-1",
            network: NetworkMonitor(forcedOffline: offline))
        let toasts = ToastCenter()
        let box = Box()
        let clock = clock
        let model = ReviewModel(
            id: id, service: review, session: session, toasts: toasts, l10n: L10n(.en), now: { clock.now },
            onUnavailable: onUnavailable
        ) { box.changed.append($0) }
        return (model, toasts, review, box)
    }

    final class Box { var changed: [ReviewItem] = [] }

    @Test func approveTakesEffectAndOffersUndo() async {
        let (model, toasts, _, box) = make("fx-risk")
        await model.open()
        await model.decide(.approve)
        #expect(model.item?.status == "approved")
        #expect(box.changed.last?.status == "approved")
        #expect(toasts.toast?.actionTitle == "Undo")
        await toasts.perform()
        #expect(model.item?.isOpen == true)
        #expect(toasts.toast?.text == "Reversed. The creator is told.")
    }

    @Test func aConflictNamesWhoDecided() async {
        let (model, _, _, _) = make("fx-conflict")
        await model.open()
        await model.decide(.approve)
        #expect(model.message?.hasPrefix("Already approved by Amina") == true)
    }

    @Test func offlineNothingIsSentOrQueued() async {
        let (model, toasts, _, box) = make("fx-risk", offline: true)
        await model.open()
        await model.decide(.approve)
        #expect(model.message == "You’re offline. Decisions need a connection.")
        #expect(box.changed.isEmpty)
        #expect(toasts.toast == nil)
        #expect(model.item?.isOpen == true)
    }

    @Test func showIsAuditedAndBlursAgainWhenIdleOrHidden() async {
        let (model, _, review, _) = make("fx-nsfw")
        await model.open()
        #expect(model.isBlurred)
        await model.reveal()
        #expect(!model.isBlurred)
        #expect(await review.reveals == ["fx-nsfw:item"])
        #expect(!model.idleExpired(at: clock.now.addingTimeInterval(59)))
        #expect(model.idleExpired(at: clock.now.addingTimeInterval(60)))
        model.hide()
        #expect(model.isBlurred)
        model.close()
        #expect(model.isBlurred)
    }

    @Test func missingReviewIsUnavailableAndRemovedFromTheQueue() async {
        let queue = QueueModel(service: FixtureReviewService(), senior: false)
        await queue.load()
        let otherIDs = queue.items.map(\.id)
        let stale = ReviewItem(id: "stale", subjectID: "v-stale", title: "Removed review")
        queue.apply(stale)
        #expect(queue.items.contains { $0.id == stale.id })
        #expect(queue.suggestions(for: "removed") == ["Removed review"])
        let (model, _, review, box) = make(stale.id) { queue.remove($0) }

        await model.open()

        #expect(model.state == .unavailable)
        #expect(model.detail == nil)
        #expect(box.changed.isEmpty)
        #expect(await review.claims.isEmpty)
        #expect(queue.items.map(\.id) == otherIDs)
        #expect(queue.suggestions(for: "removed").isEmpty)
    }

    @Test func aTemporaryLoadFailureCanBeRetried() async {
        let (model, _, review, _) = make("fx-risk") { id in
            Issue.record("Unexpected unavailable review: \(id)")
        }
        await review.setOffline(true)
        await model.open()
        #expect(model.state == .failed)

        await review.setOffline(false)
        await model.open()
        #expect(model.state == .loaded)
        #expect(model.item?.id == "fx-risk")
        model.close()
    }

    @Test func openingClaimsTheItem() async throws {
        let (model, _, review, _) = make("fx-risk")
        await model.open()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await review.claims.contains("fx-risk"))
        model.close()
    }

    @Test func conflictTextIsLocalized() {
        let at = Date(timeIntervalSince1970: 1_000)
        let now = at.addingTimeInterval(20)
        let en = ReviewModel.conflictText(decision: "approve", name: "Amina", at: at, now: now, l10n: L10n(.en))
        #expect(en.hasPrefix("Already approved by Amina"))
        let ar = ReviewModel.conflictText(decision: "reject", name: "أمينة", at: at, now: now, l10n: L10n(.ar))
        // Arabic formatting wraps each argument in direction isolates (U+2068 … U+2069).
        let plain = ar.unicodeScalars.filter { $0 != "\u{2068}" && $0 != "\u{2069}" }.map(String.init).joined()
        #expect(plain.hasPrefix("رفضه أمينة"), "\(ar)")
        #expect(
            ReviewModel.conflictText(decision: nil, name: nil, at: nil, now: now, l10n: L10n(.en))
                == "Someone else already decided this item.")
    }

    @Test func framesPutFlaggedFirst() {
        let findings = [
            ReviewFinding(id: "1", source: "frame", category: "gore", score: 0.4, atMs: 9000, mediaKey: "k9"),
            ReviewFinding(id: "2", source: "frame", category: "sexual", score: 0.9, atMs: 3000, mediaKey: "k3"),
            ReviewFinding(id: "3", source: "metadata", category: "spam", score: 0.5),
        ]
        let manifest = [ReviewFrame(key: "k0", atMs: 0, flagged: false), ReviewFrame(key: "k3", atMs: 3000, flagged: false)]
        let frames = ReviewDetail.frames(findings: findings, manifest: manifest)
        #expect(frames.map(\.key) == ["k3", "k9", "k0"])
        #expect(frames.map(\.flagged) == [true, true, false])
    }
}

/// The words of the cards of what the check found.
@Suite @MainActor struct FlagCardTests {
    private let en = L10n(.en)
    private let ar = L10n(.ar)

    private func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !["\u{2068}", "\u{2069}", "\u{200F}"].contains($0) }))
    }

    @Test func theTimeSaysHowCloseItIs() {
        func time(_ kind: ReviewFinding.Moment.Kind, to: Int?, _ l10n: L10n) -> String {
            plain(FlagCard.time(.init(kind: kind, from: 24_000, to: to, play: 21_000), l10n))
        }
        #expect(time(.exact, to: 29_000, en) == "0:24 to 0:29")
        #expect(time(.about, to: nil, en) == "About 0:24")
        #expect(time(.passage, to: 70_000, en) == "Somewhere from 0:24 to 1:10")
        #expect(time(.exact, to: 29_000, ar) == "٠:٢٤ إلى ٠:٢٩")
    }

    @Test func theCheckIsAsSureAsItsScore() {
        func sure(_ score: Double) -> String {
            plain(FlagCard.sureness(ReviewFinding(id: "1", source: "frame", category: "gore", score: score), en))
        }
        #expect(sure(0.91) == "Very sure (91%)")
        #expect(sure(0.6) == "Fairly sure (60%)")
        #expect(sure(0.3) == "Not sure (30%)")
        #expect(sure(0.1) == "Weak sign (10%)")
    }

    @Test func thePicturesAreCountedOnlyWhereTheyWere() {
        func pictures(_ checked: Int?, _ skipped: Int?, _ l10n: L10n) -> String? {
            FlagList.pictures(ReviewItem(id: "r", subjectID: "v", picturesChecked: checked, picturesSkipped: skipped), l10n)
                .map(plain)
        }
        #expect(pictures(nil, nil, en) == nil)
        #expect(pictures(0, 0, en) == nil)
        #expect(pictures(1, 0, en) == "1 picture of the video was checked.")
        #expect(pictures(62, 5, en)?.contains("Skipped: 5.") == true)
        #expect(pictures(2, nil, ar) == "فُحصت صورتان من المرئي.")
        #expect(pictures(7, nil, ar) == "فُحصت ٧ صور من المرئي.")
    }

    @Test func anEmptyListSaysWhy() {
        func nothing(_ status: String, _ cause: HoldCause?) -> String {
            FlagList.nothing(ReviewItem(id: "r", subjectID: "v", status: status, holdCause: cause))
        }
        #expect(nothing("shadow", nil) == "admin.flags.none")
        #expect(nothing("checking", nil) == "admin.flags.notYet")
        #expect(nothing("in_review", .checkFailed) == "admin.flags.unfinished")
    }

    @Test func aPassageReadsInItsOwnDirection() {
        #expect(MarkedPassage.isRightToLeft("«١٢» أرسل المبلغ"))
        #expect(!MarkedPassage.isRightToLeft("12: send it to أحمد"))
    }
}

/// The lock page starts the unlock from its own task, and SwiftUI cancels that task once "checking" replaces the page.
@Suite @MainActor struct AdminUnlockTests {
    private struct LeavesTheLockPage: DeviceUnlocking {
        func hasPasscode() -> Bool { true }
        func unlock(reason: String) async -> Bool {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
    }

    @Test func theStaffCheckOutlivesTheLockPage() async {
        let review = FixtureReviewService(role: .reviewer)
        let services = AdminServices(
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "fx-reviewer", displayName: "Fixture Reviewer")]),
            review: review, push: review)
        let session = AdminSession(
            services: services, authenticator: FixtureWebAuthenticator(), lock: LeavesTheLockPage(),
            installID: "install-test-1", network: NetworkMonitor(forcedOffline: false))
        await session.start()
        #expect(session.phase == .locked)
        let page = Task { await session.unlock(reason: "test") }
        await page.value
        #expect(page.isCancelled)
        #expect(session.phase == .ready)
        #expect(session.queue?.items.isEmpty == false)
    }
}
