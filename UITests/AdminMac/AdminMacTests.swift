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

    /// The names of the lists choose them, the open one says so, and they keep their places while a list behind More is open.
    @MainActor
    func testTheNamesOfTheListsChooseThem() {
        let app = launch()
        func part(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        let waiting = part("queue-tab-action_needed")
        let history = part("queue-tab-history")
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(waiting.isSelected, app.debugDescription)
        XCTAssertFalse(history.isSelected)
        let places = [waiting.frame, history.frame]

        history.click()
        XCTAssertTrue(row(app, "fx-old").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(history.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(waiting.isSelected)

        // An open Mac menu may be missing from the accessibility tree; the arrow keys reach its first list.
        part("queue-more-lists").click()
        usleep(500_000)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(row(app, "fx-recorded").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(waiting.isSelected || history.isSelected, "a list behind More is none of these")
        XCTAssertEqual(places, [waiting.frame, history.frame], "the names move with the list")

        waiting.click()
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waiting.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    @MainActor
    func testArabicQueue() {
        let app = launch("ar")
        XCTAssertTrue(row(app, "fx-risk").waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["بانتظارك"].firstMatch.exists)
        // The longest of the names was in two lines in a taller button, and its text on the button's edges.
        let names = ["queue-tab-action_needed", "queue-tab-history"].map {
            app.descendants(matching: .any).matching(identifier: $0).firstMatch.frame
        }
        XCTAssertEqual(names[0].height, names[1].height, accuracy: 1, "\(names)")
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
