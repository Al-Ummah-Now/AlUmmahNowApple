import XCTest

/// The Admin app on the Mac, on fixtures: split view, keyboard decisions, undo, Arabic.
final class AdminMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", "reviewer", "-AUNLanguage",
            language, "-AUNTheme", "light", "-ApplePersistenceIgnoreState", "YES",
            // Toasts stay up while XCUITest waits for the app to go idle (24 s on a busy runner).
            "-AUNFixtureUndoSeconds", "60",
        ]
        app.launchArguments += extra
        app.launch()
        return app
    }

    /// The menu bar names the app as people know it ("Admin QA", the Debug build's QA name), never the target
    /// ("AdminMac"): Xcode's generated Info.plist forced CFBundleName to the target name (scripts/check_app_names.py).
    @MainActor
    func testAppMenuIsNamedForTheApp() {
        let app = launch()
        let appMenu = app.menuBars.menuBarItems["Admin QA"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 30), app.menuBars.firstMatch.debugDescription)
        XCTAssertFalse(app.menuBars.menuBarItems["AdminMac"].exists, "the app menu is named for the target")
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "queue-row-\(id)").firstMatch
    }

    @MainActor
    func testApproveWithTheKeyboardThenUndo() {
        let app = launch()
        let item = row(app, "fx-risk")
        XCTAssertTrue(item.waitForExistence(timeout: 30))
        item.click()
        XCTAssertTrue(app.buttons["approve"].waitForExistence(timeout: 15))
        app.typeKey("a", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["toast-action"].waitForExistence(timeout: 10))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Reversed. The creator is told."].waitForExistence(timeout: 10))
    }

    /// The note why there are no answers once made the page taller than its window, and so lay below it.
    @MainActor
    func testAReviewerIsToldWhyThereAreNoAnswers() {
        let app = launch(extra: ["-AUNFixtureBoard", "usual", "-AUNAdminPage", "decisions"])
        let note = app.descendants(matching: .any).matching(identifier: "answers-closed").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 30))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(note.frame), "the note is outside the window")
    }

    @MainActor
    func testArabicQueue() {
        let app = launch("ar")
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["بانتظارك"].firstMatch.exists)
    }

    /// An alert tapped while the window is closed brings it back, on the review.
    @MainActor
    func testAnAlertOpensItsReviewWithTheWindowClosed() {
        for language in ["en", "ar"] {
            let app = launch(language, extra: ["-AUNOpenNotificationOnceClosed", "/moderation/review/fx-risk"])
            XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 30), app.debugDescription)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(app.buttons["approve"].waitForExistence(timeout: 30), app.debugDescription)
            app.terminate()
        }
    }
}
