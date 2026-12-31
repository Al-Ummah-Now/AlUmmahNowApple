import XCTest

/// The Shorts on Home and behind "See all", for review: English and Arabic, dark and light.
final class ViewerShortsFrames: XCTestCase {
    static let arguments = ["-AUNFixtureShorts", "12"]

    @MainActor func testShortsRow() throws {
        #if os(tvOS)
            throw XCTSkip("Apple TV's frames are in StoreScreenshots")
        #else
            try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil)
            continueAfterFailure = true
            for language in ["en", "ar"] {
                for theme in ["dark", "light"] { Self.record(self, language: language, theme: theme) }
            }
        #endif
    }

    @MainActor static func record(_ test: XCTestCase, language: String, theme: String) {
        let app = launch(language, theme)
        let row = app.descendants(matching: .any)["rail-shorts"].firstMatch
        #if os(tvOS)
            XCTAssertTrue(app.buttons["hero"].firstMatch.waitForExistence(timeout: 30))
            for _ in 0..<6 where !focused(app, "short-card-") {
                XCUIRemote.shared.press(.down)
                wait(1)
            }
            XCTAssertTrue(focused(app, "short-card-"), "The remote reaches the Shorts")
        #else
            scroll(app, to: app.buttons["short-card-fixture-5"].firstMatch)
        #endif
        XCTAssertTrue(row.exists)
        capture(app, test, .init(language: language, theme: theme, index: 101, name: "shorts-row"))
        #if os(tvOS)
            XCUIRemote.shared.press(.up)
            wait(1)
            XCTAssertTrue(focused(app, "shorts-see-all"), "Up from a card is See all")
            capture(app, test, .init(language: language, theme: theme, index: 102, name: "shorts-see-all-focused"))
            XCUIRemote.shared.press(.select)
        #else
            ViewerNavigationFrames.open(app.buttons["shorts-see-all"].firstMatch, in: app)
        #endif
        XCTAssertTrue(app.descendants(matching: .any)["shorts-list"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["short-card-fixture-short-4"].firstMatch.waitForExistence(timeout: 20))
        capture(app, test, .init(language: language, theme: theme, index: 103, name: "shorts-all"))
        app.terminate()
    }

    @MainActor static func launch(_ language: String, _ theme: String) -> XCUIApplication {
        var extra = arguments
        #if os(macOS)
            extra += ["-AUNWindowHeight", "840", "-AUNWindowWidth", "1280"]
        #endif
        let app = StoreScreenshot.launch(language, theme, extra: extra)
        #if os(macOS)
            if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
        #endif
        return app
    }

    @MainActor private static func capture(_ app: XCUIApplication, _ test: XCTestCase, _ shot: StoreScreenshot.Shot) {
        StoreScreenshot.capture(app, test, shot, checksEdges: false)
    }

    private static func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }

    #if os(tvOS)
        @MainActor static func focused(_ app: XCUIApplication, _ prefix: String) -> Bool {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND hasFocus == true", prefix)).firstMatch.exists
        }
    #else
        /// Scrolls Home until the whole card is on the screen, above the phone's floating bar.
        @MainActor static func scroll(_ app: XCUIApplication, to card: XCUIElement) {
            let area = app.windows.firstMatch
            XCTAssertTrue(area.waitForExistence(timeout: 30))
            for _ in 0..<14 {
                if card.exists, card.frame.height > 0, card.frame.maxY < area.frame.maxY - 100 { return }
                #if os(macOS)
                    area.scroll(byDeltaX: 0, deltaY: -140)
                #else
                    let start = area.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.6))
                    let end = area.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.42))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                #endif
            }
            XCTFail("The Shorts never came on the screen")
        }
    #endif
}
