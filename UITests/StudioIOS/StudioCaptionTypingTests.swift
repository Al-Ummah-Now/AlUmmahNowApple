import XCTest

/// The caption editor opens from inside the edit sheet: closing the keyboard keeps the typed text, the chosen caption and
/// the steps that can be undone.
final class StudioCaptionTypingTests: XCTestCase {
    @MainActor func testClosingTheKeyboardKeepsTheEdits() {
        continueAfterFailure = false
        for language in ["en", "ar"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES",
            ]
            app.launch()
            app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
            let edit = app.buttons["edit-fixture-content-1"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 30))
            reach(edit, in: app)
            edit.tap()
            XCTAssertTrue(app.buttons["edit-save"].waitForExistence(timeout: 15))
            let captions = app.buttons["edit-captions"]
            reach(captions, in: app)
            captions.tap()
            XCTAssertTrue(app.descendants(matching: .any)["captions-language-ar"].firstMatch.waitForExistence(timeout: 20))
            let version = app.buttons["version-open-ar-3"].firstMatch
            reach(version, in: app)
            version.tap()
            let cue = app.buttons["cue-c1"].firstMatch
            XCTAssertTrue(cue.waitForExistence(timeout: 20))
            cue.tap()
            let text = app.textViews["cue-text-0"].firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 10))
            text.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
            let before = text.value as? String
            text.typeText("سبحان الله")
            let typed = text.value as? String
            XCTAssertNotEqual(typed, before)
            let undo = app.buttons["editor-undo"].firstMatch
            XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 5))

            // The other caption on a wide screen, the list on a narrow one: the field goes and the keyboard with it.
            let all = app.buttons["editor-all-cues"].firstMatch
            if all.exists { all.tap() } else { app.buttons["cue-c2"].firstMatch.tap() }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
            // An editor that is built again comes back about a fifth of a second later, with nothing to undo.
            XCTAssertFalse(undo.wait(for: \.isEnabled, toEqual: false, timeout: 3), "the editor was built again")
            cue.tap()
            XCTAssertTrue(text.waitForExistence(timeout: 10))
            XCTAssertEqual(text.value as? String, typed)
            app.terminate()
        }
    }

    @MainActor private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        // Clear of the tab bar, which takes the taps of what is under it.
        let end = app.windows.firstMatch.frame.maxY - 130
        for _ in 0..<15 where !(element.exists && element.isHittable && element.frame.maxY < end) {
            app.swipeUp(velocity: .slow)
        }
    }
}
