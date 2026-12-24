import XCTest

/// Permissions in the Mac's sidebar, on fixtures: shown to roles that may see the team, with what each may do.
final class StudioTeamMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = StoreScreenshot.launch(
            language, "dark", extra: ["-AUNFixtureSignedIn", "YES", "-AUNWindowHeight", "900"] + extra)
        XCTAssertTrue(element(app, "section-home").waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    func testArabicOwnerRemovesSomeoneAfterConfirming() {
        let app = launch("ar")
        XCTAssertTrue(element(app, "section-permissions").waitForExistence(timeout: 20))
        element(app, "section-permissions").click()
        let remove = element(app, "team-remove-fixture-editor")
        XCTAssertTrue(remove.waitForExistence(timeout: 20), app.debugDescription)
        remove.click()
        XCTAssertTrue(element(app, "confirm-action").waitForExistence(timeout: 10))
        element(app, "confirm-action").click()
        XCTAssertTrue(element(app, "team-member-fixture-editor").waitForNonExistence(timeout: 10))
        XCTAssertFalse(element(app, "team-leave").exists)
    }

    @MainActor
    func testAdminManagesOnlyLowerRoles() {
        let app = launch("en", ["-AUNFixtureChannelRole", "admin"])
        XCTAssertTrue(element(app, "section-permissions").waitForExistence(timeout: 20))
        element(app, "section-permissions").click()
        XCTAssertTrue(element(app, "team-remove-fixture-editor").waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(element(app, "team-remove-fixture-admin").exists)
        XCTAssertFalse(element(app, "team-remove-fixture-owner").exists)
        XCTAssertTrue(element(app, "team-leave").waitForExistence(timeout: 5))
    }

    @MainActor
    func testEditorHasNoPermissionsSection() {
        let app = launch("en", ["-AUNFixtureChannelRole", "editor"])
        XCTAssertTrue(element(app, "section-content").waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, "section-permissions").exists)
    }
}
