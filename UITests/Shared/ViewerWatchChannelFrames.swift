import XCTest

// iPhone, iPad and Mac only: Apple TV's watch page is the full-screen player, without the channel row.
#if os(iOS) || os(macOS)
    /// Review frames of the watch page's channel row (iPhone, iPad, Mac): the page with the row under the title, an Up next
    /// card with its channel line, and the channel's page the row's name opens.
    @MainActor
    enum ViewerWatchChannelFrames {
        static func record(_ test: XCTestCase, language: String, theme: String) {
            #if os(macOS)
                let app = StoreScreenshot.launch(language, theme)
                let watch = app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch
                ViewerNavigationFrames.open(watch, in: app)
            #else
                let app = StoreScreenshot.launch(language, theme, extra: ["-AUNOpenVideo", FixtureIDs.video])
            #endif
            let link = app.buttons["watch-channel-link"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(app.staticTexts["watch-channel-subscribers"].firstMatch.waitForExistence(timeout: 15))
            StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: 50, name: "watch-channel"))

            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "up-next-channel-")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription)
            reveal(card, in: app)
            ViewerNavigationFrames.capture(
                app, test, .init(language: language, theme: theme, index: 51, name: "watch-up-next"))

            reveal(link, in: app)
            ViewerNavigationFrames.open(link, in: app)
            XCTAssertTrue(
                app.buttons["viewer-channel-tab-home"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(
                app.descendants(matching: .any)["video-card-fixture-7"].firstMatch.waitForExistence(timeout: 30),
                app.debugDescription)
            ViewerNavigationFrames.capture(
                app, test, .init(language: language, theme: theme, index: 52, name: "watch-channel-page"))
            app.terminate()
        }

        /// Scrolls until `element` is on screen, a few steps at most.
        private static func reveal(_ element: XCUIElement, in app: XCUIApplication) {
            let window = app.windows.firstMatch
            for _ in 0..<8 {
                let frame = element.frame
                let bounds = window.frame
                if frame.minY >= bounds.minY + 60, frame.maxY <= bounds.maxY - 40 { return }
                let delta: CGFloat = frame.midY > bounds.midY ? -220 : 220
                // In the element's own column: on the Mac and an iPad in landscape, Up next scrolls beside the player.
                let column = CGVector(
                    dx: min(max((frame.midX - bounds.minX) / max(bounds.width, 1), 0.05), 0.95), dy: 0.7)
                #if os(macOS)
                    window.coordinate(withNormalizedOffset: column).scroll(byDeltaX: 0, deltaY: delta)
                #else
                    let start = window.coordinate(withNormalizedOffset: column)
                    start.press(
                        forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                        withVelocity: .slow, thenHoldForDuration: 0.15)
                #endif
            }
        }
    }
#endif
