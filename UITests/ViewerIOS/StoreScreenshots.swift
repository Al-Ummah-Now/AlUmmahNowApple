import XCTest

/// App Store screenshots for iPhone and iPad (scripts/screenshots.sh); skipped in normal test runs.
final class StoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "store screenshots run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    private var home: [String] { StoreScreenshot.viewerHomeScroll }

    @MainActor
    func testSubscriptionFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        // Opens the app 20 times: 9 and a half minutes on a slow runner, with 10 the default for a test.
        executionTimeAllowance = 1500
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
                ViewerNavigationFrames.captureLifting(
                    app, self, .init(language: language, theme: theme, index: 33, name: "explore"))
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

    /// The Upcoming events and Short comments sheets, each titled in the dark header (#200).
    @MainActor
    func testSheetTitleFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            let arabic = language == "ar"
            for theme in StoreScreenshot.themes {
                let events = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureEvents", "YES"])
                ViewerNavigationFrames.open(events.buttons["events-button"].firstMatch, in: events)
                XCTAssertTrue(
                    events.staticTexts[arabic ? "الفعاليات القادمة" : "Upcoming events"].firstMatch
                        .waitForExistence(timeout: 30), events.debugDescription)
                StoreScreenshot.capture(events, self, .init(language: language, theme: theme, index: 70, name: "events"))
                events.terminate()

                let shorts = StoreScreenshot.launch(language, theme, extra: ["-AUNReviewDestination", "more"])
                ViewerNavigationFrames.open(shorts.buttons[arabic ? "المقاطع القصيرة" : "Shorts"].firstMatch, in: shorts)
                XCTAssertTrue(
                    shorts.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 30),
                    shorts.debugDescription)
                ViewerNavigationFrames.open(shorts.buttons["viewer-short-comments"].firstMatch, in: shorts)
                XCTAssertTrue(
                    shorts.staticTexts[arabic ? "التعليقات" : "Comments"].firstMatch.waitForExistence(timeout: 30),
                    shorts.debugDescription)
                StoreScreenshot.capture(
                    shorts, self, .init(language: language, theme: theme, index: 71, name: "short-comments"))
                shorts.terminate()
            }
        }
    }

    /// The live page at rest: the chat's newest message (Bilal Ahmed's) shows above the floating tab bar.
    @MainActor
    func testLiveChatFrames() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = StoreScreenshot.launch(
                    language, theme, extra: ["-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live])
                let newest = app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(4))"].firstMatch
                XCTAssertTrue(newest.waitForExistence(timeout: 30), app.debugDescription)
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 62, name: "live-chat"))
                app.terminate()
            }
        }
    }

    @MainActor
    func testStoreScreenshots() {
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let app = StoreScreenshot.launch(language, theme, extra: home)
                let card = StoreScreenshot.firstTrendingCard(app)
                XCTAssertTrue(card.waitForExistence(timeout: 30))
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 1, name: "home"))
                var watch = app
                if UIDevice.current.userInterfaceIdiom == .phone {
                    // The khutbah (FixtureIDs.shortVideo), not the hero's recitation: under the player an iPhone has
                    // room for its channel row, Like and Save, two chapters and the first Up next card's title.
                    app.terminate()
                    watch = StoreScreenshot.launch(language, theme, extra: ["-AUNOpenVideo", FixtureIDs.shortVideo])
                } else {
                    app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].tap()
                }
                XCTAssertTrue(watch.staticTexts["watch-title"].waitForExistence(timeout: 20))
                // Ends on whole content: the first Up next card under the channel row reaches the bottom of an iPhone,
                // whose page starts at the channel row under the player.
                ViewerWatchChannelFrames.rowUnderPlayer(watch)
                StoreScreenshot.capture(
                    watch, self, .init(language: language, theme: theme, index: 2, name: "watch"), edgeAttempts: 6,
                    adjustEdges: ViewerWatchChannelFrames.fit(watch))
                watch.terminate()
                if StoreScreenshot.reviewShots {
                    // Home scrolled to a section edge (`-AUNScrollTo`): "Recently added" on iPhone; on iPad, whose screen
                    // holds two rails, "Trending" with "Recently added" under it, so the frame is full to the bottom.
                    // Both land by the hero, a set distance down the page (a rail's landing takes no offset, and left
                    // the rail's title 2 points under the header). iPad, 300 points down: "Trending" sits about as far
                    // under the header as the home frame's hero, and the duration badge and title of Recently added's
                    // third row are just off screen. iPhone, 2,281 points down: the last Trending card's title and
                    // meta sit above "Recently added", and its second card's badge is off screen below the whole title
                    // on its art.
                    let pad = UIDevice.current.userInterfaceIdiom == .pad
                    let rail = pad ? "rail-trending" : "rail-recent"
                    let more = StoreScreenshot.launch(
                        language, theme, extra: ["-AUNScrollTo", pad ? "home-hero+300" : "home-hero+2281"])
                    // A card of the requested rail, on screen once scrolled to (cards above it may be unloaded, and the
                    // rail itself is not an accessibility element).
                    let card = more.buttons.matching(
                        NSPredicate(format: "identifier BEGINSWITH %@", "video-card-\(rail.dropFirst(5))-")
                    ).firstMatch
                    XCTAssertTrue(card.waitForExistence(timeout: 30))
                    StoreScreenshot.capture(more, self, .init(language: language, theme: theme, index: 3, name: "home-more"))
                    more.terminate()
                    signedInFrames(language, theme)
                }
            }
        }
    }

    /// Review-only frames of the signed-in viewer: the header's Sign in, the account sheet, a video's comments and the
    /// live chat composer, all on fixtures (`-AUNFixtureSignedIn`), never a real account.
    @MainActor
    private func signedInFrames(_ language: String, _ theme: String) {
        let guest = StoreScreenshot.launch(language, theme, extra: home + ["-AUNFixtureSignedIn", "NO"])
        XCTAssertTrue(guest.buttons["sign-in"].waitForExistence(timeout: 30))
        StoreScreenshot.capture(guest, self, .init(language: language, theme: theme, index: 4, name: "sign-in"))
        guest.terminate()

        let account = StoreScreenshot.launch(language, theme, extra: home + ["-AUNFixtureSignedIn", "YES"])
        XCTAssertTrue(account.buttons["account-button"].waitForExistence(timeout: 30))
        account.buttons["account-button"].tap()
        XCTAssertTrue(account.descendants(matching: .any)["acting-as"].waitForExistence(timeout: 20))
        StoreScreenshot.capture(account, self, .init(language: language, theme: theme, index: 5, name: "account"))
        account.terminate()

        // The comments sheet, opened from the Comments button beside Like and Save.
        let watch = StoreScreenshot.launch(
            language, theme, extra: ["-AUNFixtureSignedIn", "YES", "-AUNOpenVideo", "fixture-1"])
        let comments = watch.descendants(matching: .any)["watch-comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 30))
        comments.tap()
        XCTAssertTrue(watch.descendants(matching: .any)["comments-count"].waitForExistence(timeout: 20))
        StoreScreenshot.capture(watch, self, .init(language: language, theme: theme, index: 6, name: "comments"))
        watch.terminate()

        let live = StoreScreenshot.launch(
            language, theme,
            extra: [
                "-AUNFixtureSignedIn", "YES", "-AUNFixtureLive", "YES", "-AUNOpenLive",
                "7c2e9b41-5d0f-4a86-9e13-b8f60d2a7c55",
            ])
        XCTAssertTrue(live.descendants(matching: .any)["chat-composer"].waitForExistence(timeout: 30))
        StoreScreenshot.capture(live, self, .init(language: language, theme: theme, index: 7, name: "chat"))
        live.terminate()
    }
}
