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
                // Admin hides its Mac windows from every picture; made-up content may be shown.
                "-AUNFixtureCapturable", "YES",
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

    /// Every part of the window is where a fresh start in the language picked before sign-in puts it.
    @MainActor
    func testTheWindowIsAsAfterARestart() {
        for (from, to) in [("en", "ar"), ("ar", "en")] {
            var app = launch(to)
            press(app.buttons["sign-in"].firstMatch)
            let fresh = WindowPlaces(app, ["account-menu", "queue-row-fx-risk"])
            app.terminate()

            app = launch(from)
            press(languageSwitch(app))
            press(app.buttons["sign-in"].firstMatch)
            fresh.check(app)
            app.terminate()

            // The same with Admin open.
            app = launch(from)
            press(app.buttons["sign-in"].firstMatch)
            choose(app, to, readFrom: from)
            fresh.check(app)
            app.terminate()
        }
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let part = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(part.waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
        return part
    }

    /// Another language in the account menu.
    @MainActor
    private func choose(_ app: XCUIApplication, _ language: String, readFrom old: String) {
        press(part(app, "account-menu"))
        #if os(macOS)
            // An open Mac menu may be missing from the accessibility tree; the arrow keys reach it. "Language" is its first
            // choice, and in it come the device's language, English and Arabic.
            usleep(500_000)
            app.typeKey(.downArrow, modifierFlags: [])
            app.typeKey(old == "ar" ? .leftArrow : .rightArrow, modifierFlags: [])
            for _ in 0..<(language == "ar" ? 2 : 1) { app.typeKey(.downArrow, modifierFlags: []) }
            app.typeKey(.return, modifierFlags: [])
        #else
            press(part(app, "language-\(language)"))
        #endif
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
            press(languageSwitch(app))
            press(app.buttons["sign-in"].firstMatch)
            let queue = app.descendants(matching: .any).matching(identifier: "queue-row-fx-risk").firstMatch
            XCTAssertTrue(queue.waitForExistence(timeout: 30), app.debugDescription)
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 2, name: "after-switching"), checksEdges: false)
            app.terminate()

            // The same page in a window that opened in this language, to compare with.
            let fresh = launch(language)
            press(fresh.buttons["sign-in"].firstMatch)
            _ = part(fresh, "queue-row-fx-risk")
            StoreScreenshot.capture(
                fresh, self, .init(language: language, theme: "dark", index: 3, name: "fresh"), checksEdges: false)
            fresh.terminate()
        }
    }
}
