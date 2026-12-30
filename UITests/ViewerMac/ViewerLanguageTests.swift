import XCTest

/// The viewer's language on iPhone, iPad and Mac: in the header's settings before sign-in, and one press from the
/// account picture after it.
final class ViewerLanguageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String?, signedIn: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
            ] + (language.map { ["-AUNLanguage", $0] } ?? [])
        app.launch()
        return app
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func press(_ app: XCUIApplication, _ id: String) {
        let element = part(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
        #if os(macOS)
            element.click()
        #else
            element.tap()
        #endif
    }

    #if os(iOS)
        /// The tab on iPhone, the sidebar's row on iPad.
        @MainActor
        private func openSection(_ app: XCUIApplication, _ names: String...) {
            let named = NSPredicate(format: "label IN %@", names)
            let tab = app.tabBars.buttons.matching(named).firstMatch
            let row = app.collectionViews.descendants(matching: .any).matching(named).firstMatch
            let either = NSPredicate { _, _ in tab.exists || row.exists }
            let shown = XCTNSPredicateExpectation(predicate: either, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 30), .completed, app.debugDescription)
            if tab.exists { tab.tap() } else { row.tap() }
        }
    #endif

    @MainActor
    func testTheSettingsAreInTheHeaderBeforeSignIn() {
        let app = launch("en", signedIn: false)
        XCTAssertTrue(part(app, "sign-in").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(part(app, "settings-menu").isHittable)
    }

    @MainActor
    func testTheAccountSheetChangesTheLanguageAndTheDeviceKeepsIt() {
        var app = launch("en", signedIn: true)
        press(app, "account-button")
        press(app, "account-theme-language")
        press(app, "language-ar")
        XCTAssertTrue(part(app, "theme-light").wait(for: \.label, toEqual: "فاتح", timeout: 10))
        press(app, "theme-language-done")
        XCTAssertTrue(part(app, "language-ar").waitForNonExistence(timeout: 10))
        press(app, "account-done")
        // The header keeps its buttons, now on the left, without a restart.
        let account = part(app, "account-button")
        XCTAssertTrue(account.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertLessThan(account.frame.midX, app.windows.firstMatch.frame.midX)
        XCTAssertTrue(part(app, "settings-menu").exists, app.debugDescription)
        app.terminate()

        app = launch(nil, signedIn: true)
        press(app, "account-button")
        press(app, "account-theme-language")
        XCTAssertTrue(part(app, "language-ar").waitForExistence(timeout: 15))
        XCTAssertTrue(part(app, "language-ar").isSelected, "a restart keeps the language")
        press(app, "language-en")
        XCTAssertTrue(part(app, "theme-light").wait(for: \.label, toEqual: "Light", timeout: 10))
    }

    #if os(macOS)
        @MainActor
        private func closeSidebar(_ app: XCUIApplication) {
            press(app, "sidebar-toggle")
            XCTAssertTrue(part(app, "section-home").waitForNonExistence(timeout: 10), app.debugDescription)
        }
    #endif

    /// The whole window turned over: every part is where a fresh start in that language puts it.
    @MainActor
    func testTheWindowIsAsAfterARestart() throws {
        #if os(macOS)
            let parts = ["account-button", "settings-menu", "section-home", "home-hero"]
        #else
            let parts = ["account-button", "settings-menu", "home-hero"]
        #endif
        for (from, to) in [("en", "ar"), ("ar", "en")] {
            var app = launch(to, signedIn: true)
            let fresh = WindowPlaces(app, parts)
            #if os(macOS)
                closeSidebar(app)
                let closed = WindowPlaces(app, ["sidebar-toggle", "account-button"])
            #endif
            app.terminate()

            app = launch(from, signedIn: true)
            press(app, "account-button")
            press(app, "account-theme-language")
            #if os(macOS)
                let place = app.windows.firstMatch.frame
            #endif
            press(app, "language-\(to)")
            #if os(macOS)
                // On a small screen the end of the sheet was behind the Dock, and a press there opened another app.
                let screen = try XCTUnwrap(NSScreen.screens.first)
                XCTAssertTrue(part(app, "account-done").waitForExistence(timeout: 15))
                let limit = screen.frame.height - screen.visibleFrame.minY
                // While the window turns over, its header is taller for a moment and the sheet hangs lower.
                var end = part(app, "account-done").frame.maxY
                for _ in 0..<20 where end >= limit {
                    usleep(500_000)
                    end = part(app, "account-done").frame.maxY
                }
                XCTAssertLessThan(end, limit, "the sheet's button is out of reach")
            #endif
            // The window's own buttons rest until the sheets are gone.
            for done in ["theme-language-done", "account-done"] {
                press(app, done)
                XCTAssertTrue(part(app, done).waitForNonExistence(timeout: 15), "\(done)\n\(app.debugDescription)")
            }
            fresh.check(app)
            #if os(macOS)
                XCTAssertEqual(app.windows.firstMatch.frame, place, "the window stays where it was")
                // The first button stands beside the window's own three, not under them.
                closeSidebar(app)
                closed.check(app)
                press(app, "sidebar-toggle")
                fresh.check(app)
            #endif
            app.terminate()
        }
    }

    @MainActor
    func testReviewFrames() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for language in ["en", "ar"] {
            let app = StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "YES"])
            #if os(iOS)
                // A list that is behind another tab when the language changes.
                openSection(app, "More", "المزيد")
                openSection(app, "Home", "الرئيسية")
            #endif
            press(app, "account-button")
            XCTAssertTrue(part(app, "account-theme-language").waitForExistence(timeout: 15))
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 1, name: "account"), checksEdges: false)
            press(app, "account-theme-language")
            XCTAssertTrue(part(app, "language-ar").waitForExistence(timeout: 15))
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 2, name: "theme-and-language"), checksEdges: false)
            press(app, language == "ar" ? "language-en" : "language-ar")
            // The open page and the one behind it turn over too.
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 3, name: "chosen"), checksEdges: false)
            press(app, "theme-language-done")
            XCTAssertTrue(part(app, "language-ar").waitForNonExistence(timeout: 10))
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 4, name: "account-after-choosing"), checksEdges: false)
            press(app, "account-done")
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: "dark", index: 5, name: "after-choosing"), checksEdges: false)
            #if os(iOS)
                openSection(app, "More", "المزيد")
                StoreScreenshot.capture(
                    app, self, .init(language: language, theme: "dark", index: 6, name: "behind-a-tab"), checksEdges: false)
            #endif
            app.terminate()
        }
    }
}
