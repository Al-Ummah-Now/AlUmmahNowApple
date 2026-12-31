import XCTest

/// Admin app flows on fixtures: no network, no pushes, no AI. English and Arabic.
final class AdminFlowTests: AdminUITestCase {
    @MainActor
    private func launch(
        _ language: String = "en", signedIn: Bool = true, role: String = "reviewer", theme: String = "dark",
        extra: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNFixtureRole", role,
                "-AUNLanguage", language, "-AUNTheme", theme, "-ApplePersistenceIgnoreState", "YES",
                // Toasts stay up while XCUITest waits for the app to go idle (24 s on a busy runner).
                "-AUNFixtureUndoSeconds", "60",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "queue-row-\(id)").firstMatch
    }

    @MainActor
    private func open(_ app: XCUIApplication, _ id: String) {
        let item = row(app, id)
        XCTAssertTrue(item.waitForExistence(timeout: 30), "row \(id)")
        item.tap()
        XCTAssertTrue(app.buttons["approve"].waitForExistence(timeout: 15))
    }

    /// Scroll until `element` is on screen: lists are lazy, so a row below the fold is not in the hierarchy yet (the
    /// reasons list is taller than an iPad form sheet).
    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "\(element) is on screen")
    }

    /// Taps the part of a queue row that is on screen below the names of the lists, once a scroll has come to rest. A row
    /// taller than the screen can rest with its top under them: a tap near its top then lands there, and the review page
    /// never opens. A row that only begins at the bottom edge is brought up first.
    @MainActor
    private func tapVisiblePart(of element: XCUIElement, in app: XCUIApplication) {
        let lists = app.descendants(matching: .any).matching(identifier: "queue-tabs").firstMatch
        var (frame, top, bottom) = visiblePart(of: element, below: lists, in: app)
        for _ in 0..<4 where bottom - top <= 44 {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
            (frame, top, bottom) = visiblePart(of: element, below: lists, in: app)
        }
        XCTAssertGreaterThan(bottom - top, 44, "\(element) has a visible part below the names of the lists")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: frame.minX + frame.width * 0.3, dy: (top + bottom) / 2)).tap()
    }

    @MainActor
    private func visiblePart(
        of element: XCUIElement, below lists: XCUIElement, in app: XCUIApplication
    ) -> (frame: CGRect, top: CGFloat, bottom: CGFloat) {
        var frame = element.frame
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = element.frame
            if now == frame { break }
            frame = now
        }
        let window = app.windows.firstMatch.frame
        // Keep clear of the bottom edge, where the home indicator and the list's bottom inset sit.
        let bottom = min(frame.maxY, window.maxY - window.height * 0.15)
        return (frame, max(frame.minY, lists.frame.maxY), bottom)
    }

    @MainActor
    func testSignInShowsTheQueueSortedByDeadline() {
        let app = launch(signedIn: false)
        let signIn = app.buttons["sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Sign in to Admin"].exists)
        signIn.tap()
        let first = row(app, "fx-nsfw")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        let later = row(app, "fx-risk")
        XCTAssertTrue(later.exists)
        XCTAssertLessThan(first.frame.minY, later.frame.minY, "3 min left comes before 12 min left")
        XCTAssertTrue(first.label.contains("3 min left"), first.label)
    }

    @MainActor
    func testOpeningSignedInAsksForTheDeviceUnlockFirst() {
        let app = launch()
        // The fixture unlock answers at once; the queue only shows after it.
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 30))
    }

    @MainActor
    func testWithoutAPasscodeSignInIsRefused() {
        let app = launch(signedIn: false, extra: ["-AUNFixtureNoPasscode", "YES"])
        let signIn = app.buttons["sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.tap()
        let notice = app.staticTexts["notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(notice.label.contains("passcode"), notice.label)
    }

    @MainActor
    func testAccountPopoverOpensSignOutConfirmation() {
        let app = launch()
        let account = app.buttons["account-menu"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()
        app.buttons["sign-out"].tap()
        let cancel = app.buttons["confirm-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 10))
    }

    @MainActor
    func testSomeoneWithoutAStaffRoleIsTurnedAway() {
        let app = launch(role: "viewer")
        XCTAssertTrue(app.staticTexts["This app is for Al Ummah Now staff"].waitForExistence(timeout: 30))
        let signOut = app.buttons["sign-out"]
        XCTAssertTrue(signOut.exists)
        signOut.tap()
        XCTAssertTrue(app.buttons["sign-in"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testApproveTakesEffectAndUndoReversesIt() {
        let app = launch()
        open(app, "fx-risk")
        app.buttons["approve"].tap()
        let undo = app.buttons["toast-action"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Approved “Charity drive update”"].exists)
        XCTAssertTrue(app.staticTexts["decided"].waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(app.staticTexts["Reversed. The creator is told."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["approve"].waitForExistence(timeout: 10))
    }

    /// The decision sheet at the largest accessibility size: the reasons scroll into reach and Send works (#107).
    @MainActor
    func testRejectSheetAtTheLargestTextSize() {
        let app = launch(
            theme: "light", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        // At this size the row is below the fold of the queue (its list is lazy), so scroll to it
        let item = row(app, "fx-risk")
        XCTAssertTrue(row(app, "fx-nsfw").waitForExistence(timeout: 30))
        for _ in 0..<12 where !(item.exists && item.isHittable) {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(item.isHittable, app.debugDescription)
        // A row taller than the screen: tap the part of it that is on screen, not its centre
        tapVisiblePart(of: item, in: app)
        // The decision buttons are pinned under the review page, so they exist as soon as it opens.
        XCTAssertTrue(app.buttons["approve"].waitForExistence(timeout: 15), "the review page opens")
        let reject = app.buttons["reject"]
        scrollTo(reject, in: app)
        reject.tap()
        let title = app.staticTexts["decision-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Reject")
        let send = app.buttons["sheet-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        let reason = app.buttons["reason-spam_scam"]
        SheetEnd.bringClear(reason, in: app, below: app.staticTexts["decision-title"], above: send)
        reason.tap()
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 10))
        send.tap()
        XCTAssertTrue(app.staticTexts["Rejected “Charity drive update”"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testArabicRejectSheetUsesItsOwnHeading() {
        let app = launch("ar", theme: "light")
        open(app, "fx-risk")
        app.buttons["reject"].tap()
        let title = app.staticTexts["decision-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "رفض")
    }

    @MainActor
    func testDecisionSectionHeadersInEnglishLight() { verifyDecisionSectionHeaders("en", theme: "light") }

    @MainActor
    func testDecisionSectionHeadersInEnglishDark() { verifyDecisionSectionHeaders("en", theme: "dark") }

    @MainActor
    func testDecisionSectionHeadersInArabicLight() { verifyDecisionSectionHeaders("ar", theme: "light") }

    @MainActor
    func testDecisionSectionHeadersInArabicDark() { verifyDecisionSectionHeaders("ar", theme: "dark") }

    @MainActor
    private func verifyDecisionSectionHeaders(_ language: String, theme: String) {
        let arabic = language == "ar"
        let app = launch(language, theme: theme)
        open(app, "fx-risk")
        app.buttons["reject"].tap()
        verifyHeader("decision-reason-header", label: arabic ? "السبب" : "Reason", in: app)
        verifyHeader(
            "decision-note-header", label: arabic ? "ملاحظة لصانع المحتوى (اختيارية)" : "Note to the creator (optional)",
            in: app
        )
        app.buttons["sheet-cancel"].tap()
        // The website offers these three, and the server accepts no other.
        XCTAssertTrue(app.buttons["escalate"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["approve"].exists)
        XCTAssertFalse(app.buttons["request-changes"].exists)
    }

    @MainActor
    private func verifyHeader(_ identifier: String, label: String, in app: XCUIApplication) {
        let header = app.staticTexts[identifier]
        scrollTo(header, in: app)
        XCTAssertEqual(header.label, label)
        XCTAssertFalse(header.frame.isEmpty)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(header.frame))
        let frame = XCTAttachment(screenshot: app.screenshot())
        frame.name = label
        frame.lifetime = .keepAlways
        add(frame)
    }

    @MainActor
    func testRejectNeedsAReason() {
        let app = launch()
        open(app, "fx-risk")
        app.buttons["reject"].tap()
        let send = app.buttons["sheet-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        XCTAssertFalse(send.isEnabled)
        let reason = app.buttons["reason-spam_scam"]
        SheetEnd.bringClear(reason, in: app, below: app.staticTexts["decision-title"], above: send)
        reason.tap()
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["Rejected “Charity drive update”"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testAConflictSaysWhoDecidedFirst() {
        let app = launch()
        open(app, "fx-conflict")
        app.buttons["approve"].tap()
        let message = app.staticTexts["decision-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.label.hasPrefix("Already approved by Amina"), message.label)
    }

    @MainActor
    func testNSFWIsBlurredUntilShowAndShowIsUndone() {
        let app = launch()
        open(app, "fx-nsfw")
        let reveal = app.buttons["reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Blurred: flagged as sensitive."].exists)
        reveal.tap()
        let hide = app.buttons["hide"]
        XCTAssertTrue(hide.waitForExistence(timeout: 10))
        hide.tap()
        XCTAssertTrue(app.buttons["reveal"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOfflineTheListShowsAndDecisionsAreOff() {
        let app = launch(extra: ["-AUNFixtureOffline", "YES"])
        XCTAssertTrue(app.descendants(matching: .any)["offline"].waitForExistence(timeout: 30))
        open(app, "fx-risk")
        XCTAssertTrue(app.descendants(matching: .any)["offline-decide"].exists)
        XCTAssertFalse(app.buttons["approve"].isEnabled)
    }

    @MainActor
    func testSeniorsSeeEscalationsFirst() {
        let app = launch(role: "senior")
        let minor = row(app, "fx-minor")
        XCTAssertTrue(minor.waitForExistence(timeout: 30))
        XCTAssertLessThan(minor.frame.minY, row(app, "fx-nsfw").frame.minY)
    }

    @MainActor
    func testReviewersNeverGetMinorItems() {
        let app = launch()
        XCTAssertTrue(row(app, "fx-nsfw").waitForExistence(timeout: 30))
        XCTAssertFalse(row(app, "fx-minor").exists)
    }

    /// Switching language re-lays out every line of text. The queue must still be up within a few seconds, in either
    /// direction. The app reports (`-AUNReportLaunchTime`) the time from its root view's first appearance to the first
    /// queue row: the part the app controls. Before that the simulator spawns the process, dyld and the runtime load it
    /// (2.8-5.6 s on a 3-vCPU CI runner), then UIKit connects the scene and XCUITest's in-app agent handshakes with the
    /// runner. That last part, from `App.init` to the first frame, took 0.7-0.9 s on a quiet runner and 3.2 s on a busy
    /// one with no app code running, which failed this test at 5979 ms (Apple #44); it is logged here, not budgeted.
    /// The launch log has every phase from process start.
    @MainActor
    func testTheQueueShowsQuicklyAfterTheLanguageChanges() {
        let budget = 5000
        for (language, id) in [("en", "fx-nsfw"), ("ar", "fx-risk"), ("en", "fx-risk")] {
            let started = Date()
            let app = launch(language, extra: ["-AUNReportLaunchTime", "YES"])
            XCTAssertTrue(row(app, id).waitForExistence(timeout: 30), "\(language) queue")
            let report = app.staticTexts["queue-shown-ms"]
            XCTAssertTrue(report.waitForExistence(timeout: 10), "\(language) launch time")
            let shown = Int(report.label) ?? .max
            let firstFrame = app.staticTexts["first-frame-ms"].label
            let wall = Int(Date().timeIntervalSince(started))
            let timing = "queue at \(shown) ms after the first frame (\(firstFrame) ms after App.init)"
            XCTContext.runActivity(named: "\(language): \(timing), \(wall) s wall clock") { _ in }
            XCTAssertLessThan(shown, budget, "the \(language) queue showed \(shown) ms after the first frame")
            app.terminate()
            _ = app.wait(for: .notRunning, timeout: 30)
        }
    }

    @MainActor
    func testArabicIsRightToLeftAndSaysMarai() {
        let app = launch("ar")
        let item = row(app, "fx-risk")
        XCTAssertTrue(item.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["بانتظارك"].exists)
        // The account menu sits on the trailing edge of the queue's bar: the left in Arabic. The queue is the whole
        // window on iPhone and the sidebar on iPad, so compare with the queue column, not the window.
        let account = app.buttons["account-menu"]
        XCTAssertTrue(account.exists)
        XCTAssertLessThan(account.frame.midX, item.frame.midX, "account \(account.frame), row \(item.frame)")
        // In Arabic the queue column starts from the right: the whole window on iPhone, the right-hand sidebar on iPad.
        XCTAssertGreaterThanOrEqual(item.frame.midX + 1, app.windows.firstMatch.frame.midX)
        item.tap()
        let approve = app.buttons["approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 15))
        XCTAssertTrue(approve.label.contains("موافقة"), approve.label)
    }
}
