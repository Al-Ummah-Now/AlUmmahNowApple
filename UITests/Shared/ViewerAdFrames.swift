import XCTest

/// Our own ads, for review: the card on Home and on the video page, its menu and About this ad, in English and Arabic, dark
/// and light.
final class ViewerAdFrames: XCTestCase {
    @MainActor func testAds() throws {
        #if os(tvOS)
            throw XCTSkip("Apple TV has no ads")
        #else
            try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil)
            continueAfterFailure = true
            for language in ["en", "ar"] {
                for theme in ["dark", "light"] { Self.record(self, language: language, theme: theme) }
            }
        #endif
    }

    #if !os(tvOS)
        @MainActor private static func record(_ test: XCTestCase, language: String, theme: String) {
            func shoot(_ app: XCUIApplication, _ index: Int, _ name: String, wholeScreen: Bool = false) {
                StoreScreenshot.capture(
                    app, test, .init(language: language, theme: theme, index: index, name: name), wholeScreen: wholeScreen,
                    checksEdges: false)
            }
            let home = launch(language, theme, ad: "sponsor")
            scroll(home, to: card(home))
            shoot(home, 140, "ad-home")
            press(element(home, "ad-menu"))
            XCTAssertTrue(item(home, "ad-about").waitForExistence(timeout: 10))
            shoot(home, 141, "ad-menu", wholeScreen: true)
            press(item(home, "ad-about"))
            XCTAssertTrue(element(home, "ad-about-title").waitForExistence(timeout: 10))
            shoot(home, 142, "ad-about")
            home.terminate()
            let watch = launch(language, theme, ad: "sponsor", ["-AUNOpenVideo", "fixture-ads"])
            scroll(watch, to: card(watch))
            shoot(watch, 143, "ad-watch")
            watch.terminate()
            // A long name and address, whole in the narrowest card; on iPhone and iPad also in a very large text size.
            guard theme == "light" else { return }
            let long = launch(language, theme, ad: "long", ["-AUNOpenVideo", "fixture-ads"])
            scroll(long, to: card(long))
            shoot(long, 144, "ad-long")
            long.terminate()
            #if os(iOS)
                let size = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
                let large = launch(language, theme, ad: "long", size)
                scroll(large, to: element(large, "ad-open"))
                shoot(large, 145, "ad-large-text")
                press(element(large, "ad-menu"))
                press(item(large, "ad-about"))
                XCTAssertTrue(element(large, "ad-about-title").waitForExistence(timeout: 10))
                for _ in 0..<4 where !element(large, "ad-about-hide").isHittable { large.swipeUp(velocity: .slow) }
                large.swipeUp(velocity: .slow)
                shoot(large, 146, "ad-about-large-text")
                large.terminate()
            #endif
        }

        @MainActor static func launch(
            _ language: String, _ theme: String, ad: String?, _ more: [String] = []
        ) -> XCUIApplication {
            var extra = ViewerShortsFrames.arguments + more
            if let ad { extra += ["-AUNFixtureAds", ad] }
            #if os(macOS)
                extra += ["-AUNWindowHeight", "840", "-AUNWindowWidth", "1280", "-AUNWatchWindowHeight", "840"]
            #endif
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            #if os(macOS)
                if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
            #endif
            return app
        }

        @MainActor static func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            app.descendants(matching: .any)[id].firstMatch
        }

        @MainActor static func card(_ app: XCUIApplication) -> XCUIElement { element(app, "ad-card") }

        /// A menu's item.
        @MainActor static func item(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            #if os(macOS)
                app.menuItems[id].firstMatch
            #else
                app.buttons[id].firstMatch
            #endif
        }

        @MainActor static func press(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 15))
            #if os(macOS)
                element.click()
            #else
                element.tap()
            #endif
        }

        /// Scrolls the page until the whole card shows, above the phone's floating bar. The card only comes while its place
        /// is off the screen, so it is not there before.
        @MainActor static func scroll(_ app: XCUIApplication, to card: XCUIElement) {
            let first = app.launchArguments.contains("-AUNOpenVideo") ? "watch-title" : "home-hero"
            XCTAssertTrue(element(app, first).waitForExistence(timeout: 30))
            #if os(macOS)
                let area = app.windows.firstMatch
            #else
                // The app itself: on iPad the first window of the video page is an empty one without a size.
                let area = app
            #endif
            for _ in 0..<16 {
                if card.exists, card.frame.height > 0, card.frame.maxY < area.frame.maxY - 90 { return }
                // Over the details, which on a wide screen are a column at the end.
                let across = app.launchArguments.contains("ar") ? 0.15 : 0.85
                #if os(macOS)
                    area.coordinate(withNormalizedOffset: .init(dx: across, dy: 0.7)).scroll(byDeltaX: 0, deltaY: -140)
                #else
                    let start = area.coordinate(withNormalizedOffset: .init(dx: across, dy: 0.75))
                    let end = area.coordinate(withNormalizedOffset: .init(dx: across, dy: 0.57))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                #endif
            }
            XCTFail("The ad never came on the screen")
        }
    #endif
}
