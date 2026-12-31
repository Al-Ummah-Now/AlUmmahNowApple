import XCTest

/// Rejecting a video ends with Send, below the reasons and the note, and above the keyboard. The review frames run with
/// `AUN_FRAME_THEMES`.
final class AdminSheetEndTests: AdminUITestCase {
    @MainActor
    func testTheRejectSheetEndsWithSend() {
        for language in ["en", "ar"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", "reviewer", "-AUNLanguage", language,
                "-AUNTheme", "dark", "-ApplePersistenceIgnoreState", "YES",
            ]
            app.launch()
            let row = app.descendants(matching: .any).matching(identifier: "queue-row-fx-risk").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 30))
            row.tap()
            XCTAssertTrue(app.buttons["reject"].waitForExistence(timeout: 15))
            app.buttons["reject"].tap()
            SheetEnd.check(app, "sheet-send", after: "sheet-cancel", on: "reason-sexual", "reject \(language)")
            XCTAssertFalse(app.buttons["sheet-send"].isEnabled, "a reason comes first")
            SheetEnd.keep(self, "reject-\(language)-dark")
            let reason = app.buttons["reason-spam_scam"]
            SheetEnd.bringClear(reason, in: app, below: app.staticTexts["decision-title"], above: app.buttons["sheet-send"])
            reason.tap()
            let text = app.textViews["decision-note"].firstMatch
            let note = text.exists ? text : app.textFields["decision-note"].firstMatch
            // Clear of the bar: a tap in the middle of a field that only shows above it lands on Send.
            SheetEnd.bringClear(note, in: app, below: app.staticTexts["decision-title"], above: app.buttons["sheet-send"])
            note.tap()
            note.typeText(language == "ar" ? "يُرجى تغيير العنوان." : "Please change the title.")
            SheetEnd.checkAboveKeyboard(app, "sheet-send", after: "sheet-cancel", field: note, "reject \(language)")
            SheetEnd.keep(self, "reject-keyboard-\(language)-dark")
            app.terminate()
        }
    }

    /// Pulling the form down closes it while nothing is written in it. The person's page refreshes on a pull, and the
    /// form must not take the pull for that.
    @MainActor
    func testAPullClosesAnEmptyAccountForm() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", "admin", "-AUNFixtureBoard", "usual",
            "-AUNAdminPage", "person/p-2", "-AUNLanguage", "en", "-AUNTheme", "dark", "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        let warn = app.descendants(matching: .any).matching(identifier: "do-warn").firstMatch
        XCTAssertTrue(warn.waitForExistence(timeout: 30), app.debugDescription)
        for _ in 0..<6 where !warn.isHittable { app.swipeUp(velocity: .slow) }
        warn.tap()
        let form = app.descendants(matching: .any).matching(identifier: "account-sheet").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 15), app.debugDescription)
        let top = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 50))
        top.press(
            forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 600)), withVelocity: .fast,
            thenHoldForDuration: 0)
        XCTAssertTrue(form.waitForNonExistence(timeout: 10), app.debugDescription)
    }
}
