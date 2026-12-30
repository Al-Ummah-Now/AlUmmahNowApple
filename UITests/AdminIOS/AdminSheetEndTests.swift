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
            for _ in 0..<8 where !(note.exists && note.isHittable) { app.swipeUp(velocity: .slow) }
            note.tap()
            note.typeText(language == "ar" ? "يُرجى تغيير العنوان." : "Please change the title.")
            SheetEnd.checkAboveKeyboard(app, "sheet-send", after: "sheet-cancel", field: note, "reject \(language)")
            SheetEnd.keep(self, "reject-keyboard-\(language)-dark")
            app.terminate()
        }
    }
}
