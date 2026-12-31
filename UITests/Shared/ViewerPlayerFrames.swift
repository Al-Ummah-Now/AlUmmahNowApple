import XCTest

/// The tall player, for review: opened from a card, with More open, and on Mac and iPad with its column beside it.
final class ViewerPlayerFrames: XCTestCase {
    @MainActor func testPlayer() throws {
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
        var extra = ViewerShortsFrames.arguments + ["-AUNOpenShort", "fixture-5"]
        #if os(macOS)
            extra += ["-AUNWindowHeight", "840", "-AUNWindowWidth", "1280"]
        #endif
        let app = StoreScreenshot.launch(language, theme, extra: extra)
        #if os(macOS)
            if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
        #endif
        func shoot(_ index: Int, _ name: String) {
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: index, name: name), checksEdges: false)
        }
        let more = app.descendants(matching: .any)["viewer-short-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 40), app.debugDescription)
        wait(3)
        shoot(130, "player")
        #if os(tvOS)
            XCUIRemote.shared.press(.down)
            wait(4)
            shoot(131, "player-next")
            XCUIRemote.shared.press(language == "ar" ? .left : .right)
            wait(1)
            // The focus can be on a part of the menu's button instead of on the element with its name.
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            func onMore() -> Bool {
                more.hasFocus
                    || (focused.exists && more.frame.contains(CGPoint(x: focused.frame.midX, y: focused.frame.midY)))
            }
            for _ in 0..<8 where !onMore() {
                XCUIRemote.shared.press(.down)
                wait(0.5)
            }
            XCTAssertTrue(onMore(), "The remote reaches More: \(more.frame) \(focused.debugDescription)")
            shoot(132, "player-buttons")
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            more.click()
        #else
            more.tap()
        #endif
        wait(2)
        #if os(macOS)
            // The menu goes on under the window: the whole screen shows all of it.
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.name = "store_\(language)_\(theme)_133_player-more"
            screen.lifetime = .keepAlways
            test.add(screen)
        #else
            shoot(133, "player-more")
        #endif
        app.terminate()
        #if os(iOS)
            recordOnItsSide(test, language: language, theme: theme, extra: extra)
        #endif
        recordNothingToPlay(test, language: language, theme: theme, extra: extra)
        #if !os(tvOS)
            // The next Short: the first one's comments are off.
            let again = StoreScreenshot.launch(
                language, theme, extra: extra.map { $0 == "fixture-5" ? "fixture-4" : $0 })
            #if os(macOS)
                if !again.windows.firstMatch.waitForExistence(timeout: 5) { again.typeKey("n", modifierFlags: .command) }
            #endif
            let comments = again.descendants(matching: .any)["viewer-short-comments"].firstMatch
            XCTAssertTrue(comments.waitForExistence(timeout: 40), again.debugDescription)
            #if os(macOS)
                comments.click()
            #else
                comments.tap()
            #endif
            XCTAssertTrue(again.descendants(matching: .any)["short-description"].firstMatch.waitForExistence(timeout: 15))
            wait(2)
            StoreScreenshot.capture(
                again, test, .init(language: language, theme: theme, index: 134, name: "player-comments"), checksEdges: false)
            again.terminate()
        #endif
    }

    #if os(iOS)
        @MainActor private static func recordOnItsSide(
            _ test: XCTestCase, language: String, theme: String, extra: [String]
        ) {
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            XCTAssertTrue(
                app.descendants(matching: .any)["viewer-short-more"].firstMatch.waitForExistence(timeout: 40),
                app.debugDescription)
            XCUIDevice.shared.orientation = .landscapeLeft
            wait(3)
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: 138, name: "player-side"), checksEdges: false)
            XCUIDevice.shared.orientation = .portrait
            wait(1)
            app.terminate()
        }
    #endif

    /// A Short that is gone, one being processed, and the player after five pages of blocked channels.
    @MainActor private static func recordNothingToPlay(
        _ test: XCTestCase, language: String, theme: String, extra: [String]
    ) {
        for (index, name, short) in [
            (135, "player-gone", "gone"), (136, "player-nothing-new", "fixture-4"),
            (137, "player-processing", "fixture-not-ready"),
        ] {
            let app = StoreScreenshot.launch(
                language, theme, extra: extra.map { ["fixture-5": short, "12": "blocked"][$0] ?? $0 })
            #if os(macOS)
                if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
            #endif
            let mark = app.descendants(matching: .any)[short == "fixture-4" ? "viewer-short-title" : problem].firstMatch
            XCTAssertTrue(mark.waitForExistence(timeout: 40), app.debugDescription)
            wait(2)
            if short == "fixture-4" {
                #if os(tvOS)
                    XCUIRemote.shared.press(.down)
                #elseif os(macOS)
                    app.typeKey(.downArrow, modifierFlags: [])
                #else
                    app.descendants(matching: .any)["viewer-short-player"].firstMatch.swipeUp()
                #endif
                let note = app.descendants(matching: .any)["viewer-short-note"].firstMatch
                XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
                wait(1)
            }
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: index, name: name), checksEdges: false)
            app.terminate()
        }
    }

    #if os(tvOS)
        private static let problem = "viewer-short-problem"
    #else
        private static let problem = "retry"
    #endif

    private static func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }
}
