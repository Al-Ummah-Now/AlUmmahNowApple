import XCTest

/// Mac App Store screenshots (scripts/screenshots.sh); skipped in normal test runs.
final class StoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "store screenshots run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    /// Window heights (points) at which each frame ends below whole content, never through a card: the window bottom
    /// is a crop (UITests/Shared/FrameEdges.swift). Home ends below the first Trending row (cards to 622) and Watch
    /// below the chapters and the second Up next card's views and date (911 points down the window; the third card starts at
    /// 927), each with the 8-point gap. The channel row with Subscribe, and the Like / Save row under it, put Up next
    /// lower, so the window can no longer end between the first and second cards without cutting a chapter.
    /// Measured with the scroll indicators off (screenshot runs), which gives the content the scroller's width back.
    private let homeHeight = StoreScreenshot.viewerHomeHeight
    private let watchHeight = StoreScreenshot.viewerWatchHeight
    private var size: [String] {
        ["-AUNWindowHeight", "\(Int(homeHeight))", "-AUNWatchWindowHeight", "\(Int(watchHeight))"]
    }

    /// Launches with the review heights: up to three launches until the window has its height, so the frame is never
    /// taken at another.
    @MainActor
    private func launch(_ language: String, _ theme: String) -> XCUIApplication {
        for _ in 0..<3 {
            let app = StoreScreenshot.launch(language, theme, extra: size)
            XCTAssertTrue(StoreScreenshot.firstTrendingCard(app).waitForExistence(timeout: 30))
            if StoreScreenshot.frontWindow(app, isTall: homeHeight) { return app }
            app.terminate()
        }
        XCTFail("the window never opened \(Int(homeHeight)) points tall")
        return XCUIApplication()
    }

    @MainActor
    func testSubscriptionFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerSubscriptionFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testExploreReviewFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = StoreScreenshot.launch(language, theme, extra: ["-AUNReviewDestination", "explore"])
                let category = language == "ar" ? "القرآن والتفسير" : "Quran and Tafsir"
                XCTAssertTrue(
                    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", category))
                        .firstMatch.waitForExistence(timeout: 30), app.debugDescription)
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 33, name: "explore"))
                app.terminate()
            }
        }
    }

    @MainActor
    func testNavigationReviewFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerNavigationFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testOwnContentFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerOwnContentFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testPlayerPageFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerPlayerPageFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testChannelLiveFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerChannelLiveFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testPostPageFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerPostPageFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testDiscoveryDetailFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerDetailFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testWatchChannelReviewFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerWatchChannelFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testCaptionFontFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerCaptionFontFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testCardsSearchLanguageFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                CardsSearchLanguageFrames.record(self, language: language, theme: theme)
            }
        }
    }

    @MainActor
    func testCollaborationFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        executionTimeAllowance = 1500
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerCollaborationFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testViewerSearchReviewFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerSearchFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testStoreScreenshots() {
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = launch(language, theme)
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 1, name: "home"))
                // The hero's Watch now opens the video in its own window, which comes to the front.
                let watch = app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch
                if watch.waitForExistence(timeout: 10) {
                    watch.click()
                    XCTAssertTrue(app.staticTexts["watch-title"].waitForExistence(timeout: 20))
                    let opened = Int(app.windows.firstMatch.frame.height)
                    XCTAssertTrue(
                        StoreScreenshot.frontWindow(app, isTall: watchHeight),
                        "the watch window opened \(opened) points tall, not \(Int(watchHeight))")
                    StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 2, name: "watch"))
                }
                app.terminate()
            }
        }
    }
}
