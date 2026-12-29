import XCTest

/// The Admin app's language before sign-in, on iPhone, iPad and Mac. Signed in, it is on the settings page.
final class AdminLanguageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "NO", "-AUNFixtureRole", "reviewer", "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
            ] + (language.map { ["-AUNLanguage", $0] } ?? [])
        app.launch()
        return app
    }

    @MainActor
    private func languageSwitch(_ app: XCUIApplication) -> XCUIElement {
        let other = app.buttons["language-switch"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 30), app.debugDescription)
        return other
    }

    @MainActor
    private func press(_ element: XCUIElement) {
        #if os(macOS)
            element.click()
        #else
            element.tap()
        #endif
    }

    @MainActor
    func testTheSignInScreenChangesTheLanguageAndTheDeviceKeepsIt() {
        var app = launch("en")
        var other = languageSwitch(app)
        XCTAssertEqual(other.label, "العربية")
        XCTAssertGreaterThan(other.frame.midX, app.windows.firstMatch.frame.midX)
        press(other)
        XCTAssertTrue(other.wait(for: \.label, toEqual: "English", timeout: 10), other.label)
        XCTAssertLessThan(other.frame.midX, app.windows.firstMatch.frame.midX, "the page turned over at once")
        press(app.buttons["sign-in"].firstMatch)
        let queue = app.descendants(matching: .any).matching(identifier: "queue-row-fx-risk").firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 30), app.debugDescription)
        // The header keeps its buttons without a restart.
        let account = app.descendants(matching: .any).matching(identifier: "account-menu").firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()

        app = launch(nil)
        other = languageSwitch(app)
        XCTAssertEqual(other.label, "English", "a restart keeps the language")
        press(other)
        XCTAssertTrue(other.wait(for: \.label, toEqual: "العربية", timeout: 10), other.label)
    }

    @MainActor
    func testReviewFrames() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for language in ["en", "ar"] {
            let app = launch(language)
            _ = languageSwitch(app)
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 1, name: "sign-in"), checksEdges: false)
            app.terminate()
        }
    }
}
