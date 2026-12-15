import XCTest

/// Native passkey sign-in and "Add a passkey" on fixtures. The system passkey sheet cannot be driven in the simulator,
/// so the fixture ceremony builds the real requests and answers in its place (`-AUNFixturePasskey`).
final class StudioPasskeyTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String = "en", signedIn: Bool = false, passkey: String = "success")
        -> XCUIApplication
    {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNLanguage", language,
            "-AUNTheme", "dark", "-AUNFixturePasskey", passkey, "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        return app
    }

    @MainActor
    /// The identity button of the signed-in shell; its value names the active channel.
    private func identity(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "account-button").firstMatch
    }

    @MainActor
    private func openAccounts(_ app: XCUIApplication) {
        let account = identity(app)
        XCTAssertTrue(account.waitForExistence(timeout: 30))
        account.tap()
        let accounts = app.accountsMenuItem
        XCTAssertTrue(accounts.waitForExistence(timeout: 10))
        accounts.tap()
    }

    @MainActor
    private func dialogMessage(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(identifier: "passkey-dialog-message").firstMatch
    }

    @MainActor
    func testBothWaysToSignInAreOffered() {
        let app = launch()
        let passkey = app.buttons["sign-in-passkey"]
        XCTAssertTrue(passkey.waitForExistence(timeout: 30))
        XCTAssertEqual(passkey.label, "Sign in with a passkey")
        let another = app.buttons["sign-in"]
        XCTAssertEqual(another.label, "Sign in another way")
        XCTAssertLessThan(passkey.frame.midY, another.frame.midY)
        XCTAssertTrue(
            app.staticTexts[
                "Sign in without a password, using a passkey saved on this device, in your password manager, on your phone or on a security key."
            ].exists)
    }

    @MainActor
    func testSignInWithAPasskey() {
        let app = launch()
        let passkey = app.buttons["sign-in-passkey"]
        XCTAssertTrue(passkey.waitForExistence(timeout: 30))
        passkey.tap()
        XCTAssertTrue(identity(app).waitForExistence(timeout: 20))
    }

    @MainActor
    func testClosingThePasskeySheetShowsNothing() {
        let app = launch(passkey: "cancel")
        let passkey = app.buttons["sign-in-passkey"]
        XCTAssertTrue(passkey.waitForExistence(timeout: 30))
        passkey.tap()
        XCTAssertTrue(passkey.waitForExistence(timeout: 10))
        XCTAssertFalse(dialogMessage(app).exists)
        XCTAssertFalse(app.descendants(matching: .any)["notice"].exists)
    }

    @MainActor
    func testNoPasskeyForTheAccountOffersAnotherWay() {
        let app = launch(passkey: "noCredential")
        let passkey = app.buttons["sign-in-passkey"]
        XCTAssertTrue(passkey.waitForExistence(timeout: 30))
        passkey.tap()
        XCTAssertTrue(dialogMessage(app).waitForExistence(timeout: 10))
        XCTAssertTrue(dialogMessage(app).label.hasPrefix("We couldn't find an account for this passkey"))
        let another = app.buttons["passkey-dialog-action"]
        XCTAssertEqual(another.label, "Sign in another way")
        another.tap()
        XCTAssertTrue(identity(app).waitForExistence(timeout: 20))
    }

    @MainActor
    func testArabicSignInIsRightToLeft() {
        let app = launch("ar")
        let passkey = app.buttons["sign-in-passkey"]
        XCTAssertTrue(passkey.waitForExistence(timeout: 30))
        XCTAssertEqual(passkey.label, "الدخول بمفتاح المرور")
        XCTAssertEqual(app.buttons["sign-in"].label, "تسجيل الدخول بطريقة أخرى")
        passkey.tap()
        let card = identity(app)
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        // The card shows the account first and names the channel once channels have loaded.
        let channel = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "الأمة الآن"), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [channel], timeout: 30), .completed, card.value as? String ?? "")
    }

    @MainActor
    func testAddAPasskeyFromAccounts() {
        let app = launch(signedIn: true)
        openAccounts(app)
        let add = app.buttons["account-add-passkey"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(dialogMessage(app).waitForExistence(timeout: 10))
        XCTAssertTrue(dialogMessage(app).label.hasPrefix("Passkey added."), dialogMessage(app).label)
        app.buttons["passkey-dialog-dismiss"].tap()
        XCTAssertTrue(app.buttons["accounts-done"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testAnOldSignInSignsInAgainThenAddsThePasskey() {
        let app = launch("ar", signedIn: true, passkey: "stepUp")
        openAccounts(app)
        let add = app.buttons["account-add-passkey"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(dialogMessage(app).waitForExistence(timeout: 10))
        XCTAssertTrue(dialogMessage(app).label.hasPrefix("لحماية حسابك"), dialogMessage(app).label)
        let again = app.buttons["passkey-dialog-action"]
        XCTAssertEqual(again.label, "تسجيل الدخول مرة أخرى")
        again.tap()
        let added = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "أُضيف مفتاح المرور")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 15))
    }
}
