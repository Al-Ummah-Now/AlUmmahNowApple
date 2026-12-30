import XCTest

/// Viewer sign-in and account control on fixtures (no browser, no network): Sign in in the header, the avatar and the
/// account sheet, sign out, and delete account, in English and in Arabic.
final class ViewerAccountUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, signedIn: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark"]
        if signedIn { app.launchArguments += ["-AUNFixtureSignedIn", "YES"] }
        app.launch()
        return app
    }

    @MainActor
    func testSignInShowsTheAvatarAndSignOutReturns() {
        let app = launch("en")
        let signIn = app.buttons["sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.tap()
        let account = app.buttons["account-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 20))
        XCTAssertEqual(account.value as? String, "Maryam Siddiqui, Personal")
        // Signed in, the notifications bell is in the header.
        XCTAssertTrue(app.buttons["notifications-bell"].waitForExistence(timeout: 10))
        account.tap()
        XCTAssertTrue(app.descendants(matching: .any)["acting-as"].waitForExistence(timeout: 10))
        app.revealInAccountSheet("account-sign-out").tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["notifications-bell"].exists)
    }

    @MainActor
    func testSwitchChannelAndReturnToPersonal() {
        let app = launch("en", signedIn: true)
        let account = app.buttons["account-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()
        let actingAs = app.buttons["acting-as"]
        XCTAssertTrue(actingAs.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["identity-fixture-channel"].exists, "The Act as list starts closed")
        actingAs.tap()
        XCTAssertTrue(app.buttons["identity-fixture-channel-2"].waitForExistence(timeout: 10))
        app.buttons["identity-fixture-channel"].tap()
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Al Ummah Now"), object: actingAs)
        XCTAssertEqual(XCTWaiter.wait(for: [picked], timeout: 10), .completed)
        app.buttons["account-done"].tap()
        XCTAssertEqual(account.value as? String, "Al Ummah Now")
        account.tap()
        app.buttons["acting-as"].tap()
        app.buttons["identity-personal"].tap()
        app.buttons["account-done"].tap()
        XCTAssertEqual(account.value as? String, "Maryam Siddiqui, Personal")
    }

    @MainActor
    func testArabicAccountSheetDeletesTheAccount() {
        let app = launch("ar", signedIn: true)
        let account = app.buttons["account-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        // Right to left: the header's trailing controls, the account among them, sit on the left.
        XCTAssertLessThan(account.frame.midX, app.windows.firstMatch.frame.midX)
        account.tap()
        XCTAssertTrue(app.descendants(matching: .any)["acting-as"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["حسابك"].exists)
        app.revealInAccountSheet("account-delete").tap()
        let field = app.textFields["delete-account-confirm-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["delete-account-confirm"].isEnabled)
        field.tap()
        field.typeText("حذف")
        app.buttons["delete-account-confirm"].tap()
        XCTAssertTrue(app.buttons["sign-in"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["notice"].waitForExistence(timeout: 10))
    }
}

extension XCUIApplication {
    /// A button at the end of the open account sheet, scrolled on screen. With the person's channels in it the sheet is
    /// longer than an iPad shows, and the list makes a row only once it scrolls near: on 2026-12-30 "Sign out" began 21
    /// points below the sheet's edge and was not there to tap.
    @MainActor
    func revealInAccountSheet(_ identifier: String) -> XCUIElement {
        let button = buttons[identifier]
        var tries = 0
        while !(button.exists && button.isHittable) && tries < 5 {
            swipeUp()
            tries += 1
        }
        XCTAssertTrue(button.exists && button.isHittable, "\(identifier) is not in the account sheet")
        return button
    }
}
