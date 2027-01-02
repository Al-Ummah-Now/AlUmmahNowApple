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
                if name != "ad-menu", !name.hasPrefix("ad-about") { checkCard(app, "\(language) \(index) \(name)") }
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
            let name = launch(language, theme, ad: "long")
            scroll(name, to: card(name))
            shoot(name, 147, "ad-long-home")
            name.terminate()
            #if os(macOS)
                // The smallest windows.
                let home900 = launch(language, theme, ad: "long", window: .init(width: 900, height: 572))
                scroll(home900, to: card(home900))
                shoot(home900, 152, "ad-home-small")
                home900.terminate()
                let watch860 = launch(
                    language, theme, ad: "long", ["-AUNOpenVideo", "fixture-ads"], window: .init(width: 860, height: 532))
                scroll(watch860, to: card(watch860))
                shoot(watch860, 153, "ad-watch-small")
                watch860.terminate()
            #endif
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
                // The same on its side.
                XCUIDevice.shared.orientation = .landscapeLeft
                defer { XCUIDevice.shared.orientation = .portrait }
                shoot(large, 149, "ad-about-large-text-side")
                large.terminate()
                XCUIDevice.shared.orientation = .portrait
                let largeWatch = launch(language, theme, ad: "long", size + ["-AUNOpenVideo", "fixture-ads"])
                scroll(largeWatch, to: element(largeWatch, "ad-open"))
                shoot(largeWatch, 148, "ad-watch-large-text")
                largeWatch.terminate()
                guard UIDevice.current.userInterfaceIdiom == .pad else { return }
                // As wide as the narrowest part of a split screen.
                for (index, page, more) in [(152, "home", []), (153, "watch", ["-AUNOpenVideo", "fixture-ads"])]
                    as [(Int, String, [String])]
                {
                    let narrow = launch(
                        language, theme, ad: "long", more + ["-AUNNarrowUpright", "YES", "-AUNNarrowWidth", "320"])
                    scroll(narrow, to: card(narrow))
                    shoot(narrow, index, "ad-\(page)-narrow")
                    narrow.terminate()
                }
                XCUIDevice.shared.orientation = .landscapeLeft
                for (index, page, more) in [(150, "home", []), (151, "watch", ["-AUNOpenVideo", "fixture-ads"])]
                    as [(Int, String, [String])]
                {
                    let side = launch(language, theme, ad: "long", more)
                    scroll(side, to: card(side))
                    shoot(side, index, "ad-\(page)-side")
                    side.terminate()
                }
            #endif
        }

        @MainActor static func launch(
            _ language: String, _ theme: String, ad: String?, _ more: [String] = [],
            window: CGSize = .init(width: 1280, height: 840)
        ) -> XCUIApplication {
            var extra = ViewerShortsFrames.arguments + more
            if let ad { extra += ["-AUNFixtureAds", ad] }
            #if os(macOS)
                let (width, height) = ("\(Int(window.width))", "\(Int(window.height))")
                extra += ["-AUNWindowHeight", height, "-AUNWindowWidth", width, "-AUNWatchWindowHeight", height]
            #endif
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            #if os(macOS)
                if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
            #endif
            return app
        }

        /// Where the test looks. On a Mac a video has a window of its own, and Home stands behind it with its own ad: only the
        /// video's window counts there.
        @MainActor static func page(_ app: XCUIApplication) -> XCUIElement {
            #if os(macOS)
                if app.launchArguments.contains("-AUNOpenVideo") {
                    return app.windows.containing(.any, identifier: "watch-title").firstMatch
                }
            #endif
            return app
        }

        @MainActor static func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            page(app).descendants(matching: .any)[id].firstMatch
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

        /// Every text of the card has a place of its own, and all of them are inside the card. Its edges are taken from its
        /// picture, its menu and its link, the last line: the card's own frame grows with a text that runs out of it.
        @MainActor static func checkCard(_ app: XCUIApplication, _ place: String) {
            // Neighbours may touch, and the link's touch area is a little larger than its text.
            let whole = ["ad-picture", "ad-menu", "ad-open"]
                .map { element(app, $0).frame }.reduce(CGRect.null) { $0.union($1) }
            let texts = ["ad-label", "ad-sponsor", "ad-headline", "ad-body", "ad-open"]
                .filter { $0 != "ad-body" || element(app, $0).exists }
                .map { id in (id: id, frame: element(app, id).frame.insetBy(dx: 2, dy: id == "ad-open" ? 5 : 2)) }
            for (index, text) in texts.enumerated() {
                XCTAssertFalse(text.frame.isEmpty, "\(place): \(text.id) has no size")
                XCTAssertTrue(whole.contains(text.frame), "\(place): \(text.id) \(text.frame) leaves the card \(whole)")
                for other in texts[(index + 1)...] {
                    XCTAssertFalse(
                        text.frame.intersects(other.frame),
                        "\(place): \(text.id) \(text.frame) lies on \(other.id) \(other.frame)")
                }
            }
        }

        /// Scrolls the page until the whole card shows, above the phone's floating bar. The card only comes while its place
        /// is off the screen, so it is not there before.
        @MainActor static func scroll(_ app: XCUIApplication, to card: XCUIElement) {
            let first = app.launchArguments.contains("-AUNOpenVideo") ? "watch-title" : "home-hero"
            XCTAssertTrue(element(app, first).waitForExistence(timeout: 30))
            #if os(macOS)
                let area = app.launchArguments.contains("-AUNOpenVideo") ? page(app) : app.windows.firstMatch
            #else
                // The app itself: on iPad the first window of the video page is an empty one without a size.
                let area = app
            #endif
            for _ in 0..<30 {
                if card.exists, card.frame.height > 0, card.frame.maxY < area.frame.maxY - 90 { return }
                // Over the details, which on a wide screen are a column at the end.
                let isNarrow = app.launchArguments.contains("-AUNNarrowWidth")
                let across = isNarrow ? 0.5 : app.launchArguments.contains("ar") ? 0.15 : 0.85
                #if os(macOS)
                    area.coordinate(withNormalizedOffset: .init(dx: across, dy: 0.7)).scroll(byDeltaX: 0, deltaY: -140)
                #else
                    // On an iPad on its side the player fills the page down to here, and its time bar keeps a drag.
                    let isUnderPlayer = app.launchArguments.contains("-AUNOpenVideo") && area.frame.width > area.frame.height
                    let (from, to) = isUnderPlayer ? (0.93, 0.78) : (0.75, 0.57)
                    let start = area.coordinate(withNormalizedOffset: .init(dx: across, dy: from))
                    let end = area.coordinate(withNormalizedOffset: .init(dx: across, dy: to))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                #endif
            }
            XCTFail("The ad never came on the screen")
        }
    #endif
}
