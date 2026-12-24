import XCTest

/// A channel's Permissions page from the identity menu, the person's own invitations and leaving, on fixtures.
final class StudioTeamUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "YES"] + extra)
        ShareSteps.openIdentityMenu(app)
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Scrolls the page to a control and taps it.
    @MainActor
    private func tap(_ app: XCUIApplication, _ identifier: String) {
        let target = element(app, identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 15), "\(identifier)\n\(app.debugDescription)")
        for _ in 0..<8 where !target.isHittable { app.swipeUp(velocity: .slow) }
        target.tap()
    }

    /// Isolated values («⁨…⁩») compare without their invisible marks.
    @MainActor
    private func label(_ app: XCUIApplication, _ identifier: String) -> String {
        let found = element(app, identifier)
        XCTAssertTrue(found.waitForExistence(timeout: 15), "\(identifier)\n\(app.debugDescription)")
        return found.label.filter { !"\u{2066}\u{2067}\u{2068}\u{2069}".contains($0) }
    }

    @MainActor
    private func openPermissions(_ app: XCUIApplication) {
        XCTAssertTrue(app.permissionsMenuItem.waitForExistence(timeout: 10), app.debugDescription)
        app.permissionsMenuItem.tap()
        XCTAssertTrue(element(app, "team-member-fixture-creator").waitForExistence(timeout: 20), app.debugDescription)
    }

    @MainActor
    func testArabicOwnerManagesTheTeam() {
        let app = launch("ar")
        openPermissions(app)
        // The owner manages everyone else, and has nobody to hand the channel to here.
        XCTAssertTrue(element(app, "team-remove-fixture-admin").exists)
        XCTAssertFalse(element(app, "team-remove-fixture-creator").exists)
        XCTAssertFalse(element(app, "team-leave").exists)

        tap(app, "team-role-fixture-editor")
        let moderator = app.buttons.matching(NSPredicate(format: "label == %@", "مراقب القناة")).firstMatch
        XCTAssertTrue(moderator.waitForExistence(timeout: 10), app.debugDescription)
        moderator.tap()
        XCTAssertEqual(label(app, "team-message"), "تم تحديث الدور.")

        tap(app, "team-remove-fixture-editor")
        tap(app, "confirm-cancel")
        XCTAssertTrue(element(app, "team-member-fixture-editor").exists)
        tap(app, "team-remove-fixture-editor")
        tap(app, "confirm-action")
        XCTAssertTrue(element(app, "team-member-fixture-editor").waitForNonExistence(timeout: 10))

        tap(app, "team-cancel-fixture-invite-2")
        XCTAssertTrue(element(app, "team-invite-fixture-invite-2").waitForNonExistence(timeout: 10))
    }

    /// Asked for in the moment the channel opens, as a team notification does, the page comes and stays.
    @MainActor
    func testPermissionsAskedForWithTheChannelStayOpen() {
        let app = StoreScreenshot.launch(
            "en", "dark", extra: ["-AUNFixtureSignedIn", "YES", "-AUNOpenTeamSheet", "permissions"])
        XCTAssertTrue(element(app, "team-member-fixture-creator").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(element(app, "team-member-fixture-creator").waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testInviteIsRefusedBesideTheFormThenSent() {
        let app = launch("en")
        openPermissions(app)
        tap(app, "team-invitee")
        app.textFields["team-invitee"].typeText("@hu")
        tap(app, "team-suggestion-huda")
        tap(app, "team-invite-send")
        XCTAssertEqual(label(app, "team-invite-message"), "This person already has a pending invitation.")

        let field = app.textFields["team-invitee"]
        tap(app, "team-invitee")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "guest.two@example.org")
        tap(app, "team-invite-send")
        XCTAssertEqual(label(app, "team-invite-message"), "Invitation sent. They get the role when they accept.")
    }

    @MainActor
    func testEditorHasNoPageButCanLeave() {
        let app = launch("en", ["-AUNFixtureChannelRole", "editor"])
        XCTAssertTrue(app.leaveMenuItem.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.permissionsMenuItem.exists)
        app.leaveMenuItem.tap()
        tap(app, "confirm-action")
        XCTAssertTrue(element(app, "confirm-action").waitForNonExistence(timeout: 10))
        // Studio moves to another of the person's channels.
        let button = element(app, "account-button")
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "NOT value CONTAINS %@", "Al Ummah Now"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 15), .completed, button.value as? String ?? "")
    }

    @MainActor
    func testArabicInvitationsAreAnswered() {
        let app = launch("ar", ["-AUNFixtureInvitations", "YES"])
        XCTAssertTrue(app.invitationsMenuItem.waitForExistence(timeout: 10), app.debugDescription)
        app.invitationsMenuItem.tap()
        tap(app, "invitation-decline-fixture-invitation-2")
        XCTAssertTrue(element(app, "invitation-decline-fixture-invitation-2").waitForNonExistence(timeout: 10))
        tap(app, "invitation-accept-fixture-invitation-1")
        XCTAssertEqual(label(app, "invitations-message"), "انضممت إلى استوديو السيرة بدور محرر.")
        tap(app, "invitations-open")
        let button = element(app, "account-button")
        let opened = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "استوديو السيرة"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 15), .completed, button.value as? String ?? "")
    }
}
