import XCTest

/// The viewer app against QA: signs in through auth.qa with the shared sign-in (UITests/Shared/LiveQASignIn.swift),
/// opens the account sheet in English and Arabic, then signs out, which revokes the session it made.
final class LiveQAViewerSignInTests: LiveQATestCase {
    override var appName: String { "Viewer" }

    @MainActor
    func testViewerSignInThroughAuth() throws {
        let app = try launchSignedIn()
        let account = app.buttons["account-button"]
        XCTAssertTrue(account.waitForExistence(timeout: 60))
        keep("viewer-signed-in")
        account.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["acting-as"].waitForExistence(timeout: 10),
            "The viewer account sheet did not show the account name.")
        XCTAssertTrue(app.buttons["account-delete"].exists, "The viewer account sheet had no Delete account.")
        keep("viewer-account-en")
        app.buttons["account-done"].tap()

        // The session survives a relaunch, in Arabic.
        app.terminate()
        app.launchArguments = ["-AUNLanguage", "ar", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(account.waitForExistence(timeout: 30), "The viewer was signed out after a relaunch.")
        account.tap()
        XCTAssertTrue(app.descendants(matching: .any)["acting-as"].waitForExistence(timeout: 10))
        keep("viewer-account-ar")

        app.revealInAccountSheet("account-sign-out").tap()
        XCTAssertTrue(app.buttons["confirm-action"].waitForExistence(timeout: 10))
        app.buttons["confirm-action"].tap()
        XCTAssertTrue(
            app.buttons["sign-in"].waitForExistence(timeout: 30), "The viewer did not return to Sign in after sign-out.")
    }
}
