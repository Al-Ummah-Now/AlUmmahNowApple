import XCTest

/// App Store screenshots for Apple TV (scripts/screenshots.sh); skipped in normal test runs.
final class StoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "store screenshots run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    @MainActor
    func testSubscriptionFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerSubscriptionFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testShortsRowFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerShortsFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testBarFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerBarFrames.record(self, language: language, theme: theme) }
        }
    }

    @MainActor
    func testPlayerFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerPlayerFrames.record(self, language: language, theme: theme) }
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
    func testDiscoveryDetailFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes { ViewerDetailFrames.record(self, language: language, theme: theme) }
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

    /// Dark only: the titles do not depend on the theme.
    @MainActor
    func testPageTitleFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for page in TVPage.all(language) { page.record(self, language: language, theme: "dark") }
        }
    }

    @MainActor
    func testFocusFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                for page in TVFocusPage.all(language) { page.record(self, language: language, theme: theme) }
            }
        }
    }

    @MainActor
    func testStoreScreenshots() {
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = StoreScreenshot.launch(language, theme)
                XCTAssertTrue(app.buttons["hero"].waitForExistence(timeout: 30))
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 1, name: "home"))
                XCUIRemote.shared.press(.down)
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 2, name: "rail"))
                app.terminate()
            }
        }
    }
}
