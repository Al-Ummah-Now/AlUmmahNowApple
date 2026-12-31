import XCTest

/// The phone's bar and the larger screens' menu, for review: each page of the bar, as a guest and signed in.
final class ViewerBarFrames: XCTestCase {
    @MainActor func testBar() throws {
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
        var pages = [("home", false), ("shorts", false), ("more", false), ("explore", false)]
        #if os(iOS)
            pages += [("home", true), ("search", false)]
            if UIDevice.current.userInterfaceIdiom == .phone {
                pages += [("subscriptions", false), ("you", false), ("subscriptions", true), ("you", true), ("more", true)]
            }
        #endif
        for (index, page) in pages.enumerated() {
            var extra = ["-AUNReviewDestination", page.0]
            if page.1 { extra += ["-AUNFixtureSignedIn", "YES"] }
            #if os(macOS)
                extra += ["-AUNWindowHeight", "840", "-AUNWindowWidth", "1280"]
            #endif
            let app = StoreScreenshot.launch(language, theme, extra: extra)
            #if os(macOS)
                if !app.windows.firstMatch.waitForExistence(timeout: 5) { app.typeKey("n", modifierFlags: .command) }
            #endif
            if page.0 == "shorts" {
                XCTAssertTrue(
                    app.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 30))
            }
            StoreScreenshot.capture(
                app, test,
                .init(language: language, theme: theme, index: 110 + index, name: "\(page.0)\(page.1 ? "-signed-in" : "")"),
                checksEdges: false)
            app.terminate()
        }
    }
}
