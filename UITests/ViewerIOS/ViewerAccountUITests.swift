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
        XCTAssertEqual(account.value as? String, "Maryam Siddiqui")
        // Signed in, the notifications bell is in the header.
        XCTAssertTrue(app.buttons["notifications-bell"].waitForExistence(timeout: 10))
        account.tap()
        XCTAssertTrue(app.descendants(matching: .any)["identity-personal"].waitForExistence(timeout: 10))
        app.buttons["account-sign-out"].tap()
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
        app.buttons["identity-fixture-channel"].tap()
        app.buttons["account-done"].tap()
        XCTAssertEqual(account.value as? String, "Al Ummah Now")
        account.tap()
        app.buttons["identity-personal"].tap()
        app.buttons["account-done"].tap()
        XCTAssertEqual(account.value as? String, "Maryam Siddiqui")
    }

    @MainActor
    func testArabicAccountSheetDeletesTheAccount() {
        let app = launch("ar", signedIn: true)
        let account = app.buttons["account-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        // Right to left: the header's trailing controls, the account among them, sit on the left.
        XCTAssertLessThan(account.frame.midX, app.windows.firstMatch.frame.midX)
        account.tap()
        XCTAssertTrue(app.buttons["account-delete"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["حسابك"].exists)
        app.buttons["account-delete"].tap()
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
