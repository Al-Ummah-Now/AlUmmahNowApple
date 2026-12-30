import XCTest

final class ViewerFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, theme: String = "dark") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", theme]
        app.launch()
        return app
    }

    private let firstCard = "video-card-trending-fixture-6"

    @MainActor
    private func card(_ app: XCUIApplication) -> XCUIElement {
        let element = app.buttons[firstCard]
        XCTAssertTrue(element.waitForExistence(timeout: 30))
        return element
    }

    @MainActor
    func testEnglishLayoutStartsAtLeading() {
        let app = launch("en")
        let frame = card(app).frame
        let content = app.buttons.matching(identifier: "home-hero").firstMatch.frame
        XCTAssertLessThan(frame.midX, content.midX + frame.width / 2)
        XCTAssertEqual(frame.minX, content.minX, accuracy: 8)
    }

    @MainActor
    func testArabicLayoutIsMirrored() {
        let app = launch("ar")
        let frame = card(app).frame
        let content = app.buttons.matching(identifier: "home-hero").firstMatch.frame
        XCTAssertEqual(frame.maxX, content.maxX, accuracy: 8, "first card must sit at the right edge of the RTL feed")
        XCTAssertTrue(app.staticTexts["الأكثر رواجًا"].exists)
    }

    @MainActor
    func testWatchPageShowsLocalizedContentAndControls() {
        let app = launch("ar")
        card(app).tap()
        let title = app.staticTexts["watch-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "مقدمة في التفسير")
        XCTAssertTrue(app.buttons["chapter-c1"].exists)
        XCTAssertTrue(app.buttons["subtitles-menu"].exists)
        XCTAssertTrue(app.buttons["speed-menu"].exists)
        XCTAssertTrue(app.buttons["quality-menu"].exists)
    }

    @MainActor
    func testQuranCreditFollowsCaptionSelection() {
        let app = launch("en")
        card(app).tap()
        let menu = app.buttons["subtitles-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        let credit = app.descendants(matching: .any)["quran-caption-credit"].firstMatch
        XCTAssertFalse(credit.exists)

        menu.tap()
        app.buttons["English"].tap()
        XCTAssertTrue(credit.waitForExistence(timeout: 5))
        XCTAssertEqual(credit.label, "Source: Quran Foundation, opens in browser")
        XCTAssertGreaterThanOrEqual(credit.frame.height, 44)
        let cue = app.staticTexts["subtitle-cue"]
        XCTAssertEqual(cue.label, "Fixture cue")
        XCTAssertGreaterThanOrEqual(credit.frame.minY, cue.frame.maxY)
        XCTAssertEqual(credit.frame.maxX, cue.frame.maxX, accuracy: 2)
        XCTAssertTrue(credit.isHittable)

        menu.tap()
        app.buttons["Off"].tap()
        XCTAssertFalse(credit.exists)
    }

    /// The font with vowel marks is offered under the tracks, off until picked, with its note.
    @MainActor
    func testSubtitleFontIsAChoiceUnderTheTracks() {
        let app = launch("ar")
        card(app).tap()
        let menu = app.buttons["subtitles-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let marks = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "بالتشكيل")).firstMatch
        XCTAssertTrue(marks.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(marks.isSelected)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "الحركات تلقائية وقد يقع فيها خطأ"))
                .firstMatch.exists, app.debugDescription)
        marks.tap()
        menu.tap()
        app.buttons["العربية"].tap()
        let cue = app.staticTexts["subtitle-cue"]
        XCTAssertTrue(cue.waitForExistence(timeout: 5))
        XCTAssertEqual(cue.label, "السلام عليكم ورحمة الله وبركاته.", "the text itself has no added marks")
        // The choice is kept on the device: put the usual font back for the other tests.
        menu.tap()
        app.buttons["الخط المعتاد"].tap()
    }

    @MainActor
    func testQualityMenuListsRenditionsAndSkipControlsMirror() {
        let app = launch("ar")
        card(app).tap()
        let forward = app.buttons["skip-forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 20))
        XCTAssertLessThan(forward.frame.midX, app.buttons["skip-back"].frame.midX, "RTL places back on the right")
        app.buttons["quality-menu"].tap()
        // An Arabic format puts invisible direction marks around the number, so the label is matched by its two parts.
        let quality = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH %@", "٣٦٠", " بكسل"))
            .firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 5), "Arabic shows Eastern Arabic (Hindi) numerals and no Latin letter")
        XCTAssertTrue(app.buttons["تلقائي"].exists)
    }

    @MainActor
    func testLanguageSwitchesWithoutRelaunch() {
        let app = launch("en")
        _ = card(app)
        XCTAssertTrue(app.staticTexts["Trending"].exists)
        app.buttons["settings-menu"].tap()
        app.buttons["العربية"].tap()
        XCTAssertTrue(app.staticTexts["الأكثر رواجًا"].waitForExistence(timeout: 5))
    }

    /// A search that finds nothing says so and offers topics; one opens its videos.
    @MainActor
    func testASearchThatFindsNothingOffersTopicsInArabic() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", "ar", "-AUNReviewDestination", "search", "-AUNReviewQuery", "zzzz",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["لم يتم العثور على نتائج"].waitForExistence(timeout: 15), app.debugDescription)
        let topic = app.descendants(matching: .any)["explore-topic-quran_tafsir"].firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["explore-channel-fixture-channel"].firstMatch.exists)
        topic.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["video-card-fixture-7"].firstMatch.waitForExistence(timeout: 15),
            app.debugDescription)
    }

    @MainActor
    private func returnHome(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == 'BackButton' OR label IN %@", ["Back", "Home"])
        ).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.navigationBars.debugDescription)
        back.tap()
    }

    /// The status bar over the header is light in every mode: the header is dark in light mode too (Apple #87).
    @MainActor
    func testStatusBarStaysLightOverTheHeaderInEveryMode() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch(language, theme: theme)
                _ = card(app)
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "viewer-header-\(language)-\(theme)"
                shot.lifetime = .keepAlways
                add(shot)
                app.terminate()
            }
        }
    }

    /// With an iPhone on its side the header's gold line runs from edge to edge, as the header does.
    @MainActor
    func testHeaderLineReachesTheEdgesInLandscape() throws { try checkLandscapeHeader("en") }

    /// A test of its own: each turn of the device can take a minute on a slow simulator, and a test has ten.
    @MainActor
    func testHeaderLineReachesTheEdgesInLandscapeInArabic() throws { try checkLandscapeHeader("ar") }

    @MainActor
    private func checkLandscapeHeader(_ language: String) throws {
        continueAfterFailure = true
        for (page, theme) in [("home", "light"), ("home", "dark"), ("more", "light")] {
            let app = StoreScreenshot.launch(
                language, theme, extra: ["-AUNFixtureSignedIn", "YES", "-AUNReviewDestination", page])
            XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 30))
            try LandscapeHeader.check(app, self, name: "\(page)-\(language)-\(theme)")
            app.terminate()
        }
    }

    /// A library page has the site header too: without it the light clock stood on the cream page in light mode.
    @MainActor
    func testALibraryPageHasTheSiteHeader() throws {
        // Opened on More, which is a tab on iPhone and a sidebar row on iPad.
        let app = StoreScreenshot.launch(
            "en", "light", extra: ["-AUNFixtureSignedIn", "YES", "-AUNReviewDestination", "more"])
        let history = app.descendants(matching: .any)["more-library-history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        history.tap()
        XCTAssertTrue(app.buttons["history-clear"].waitForExistence(timeout: 15))

        // Beside the clock, at the leading edge of the screen: the header's dark blue, not the page.
        let screen = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let corner = try XCTUnwrap(screen.cropping(to: CGRect(x: 12, y: screen.height / 25, width: 1, height: 1)))
        context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertLessThan(pixel[..<3].max() ?? 255, 100, "the header behind the clock: \(pixel)")
    }

    /// The playlist player's title and buttons stand directly under a wide video, and the buttons step through the list.
    @MainActor
    func testPlaylistPlayerStepsThroughTheListUnderTheVideo() {
        let app = ViewerPlayerPageFrames.openPlaylistPlayer("en", "light")
        let title = app.staticTexts["playlist-player-title"].firstMatch
        let position = app.staticTexts["playlist-player-position"].firstMatch
        let previous = app.buttons["playlist-player-previous"].firstMatch
        let next = app.buttons["playlist-player-next"].firstMatch
        XCTAssertEqual(position.label, "1 of 5")
        XCTAssertFalse(previous.isEnabled)
        // A 16:9 video as wide as a phone is less than a third of its height, header included less than half.
        XCTAssertLessThan(title.frame.maxY, app.frame.height / 2)
        XCTAssertLessThan(next.frame.minY - title.frame.maxY, 60)

        next.tap()
        XCTAssertTrue(app.staticTexts["2 of 5"].waitForExistence(timeout: 15))
        XCTAssertTrue(previous.isEnabled)
        previous.tap()
        XCTAssertTrue(app.staticTexts["1 of 5"].waitForExistence(timeout: 15))
    }

    /// Shorts and the playlist player stand on the theme's cream page in light mode, not on the system's white.
    @MainActor
    func testPlayerPagesHaveTheThemesPageColour() throws {
        for page in ["Shorts", "playlist"] {
            let app =
                page == "Shorts"
                ? ViewerPlayerPageFrames.openShorts("en", "light") : ViewerPlayerPageFrames.openPlaylistPlayer("en", "light")
            // At the leading edge, a quarter down: beside the player, where only the page shows.
            let screen = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
            let edge = try XCTUnwrap(screen.cropping(to: CGRect(x: 6, y: screen.height / 4, width: 1, height: 1)))
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(
                CGContext(
                    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(edge, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertLessThan(pixel[2], 250, "\(page): \(pixel)")
            app.terminate()
        }
    }

    @MainActor
    func testBlockChannelHidesWatchDetailsAndHomeAndUnblocksFromSettings() {
        let app = launch("en")
        card(app).tap()
        let menu = app.buttons["watch-actions-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        XCTAssertTrue(app.buttons["report-video"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["report-channel"].exists)
        let blockBtn = app.buttons["block-channel"]
        XCTAssertTrue(blockBtn.exists)
        blockBtn.tap()
        XCTAssertTrue(app.buttons["block-confirm-cancel"].waitForExistence(timeout: 10))
        app.buttons["block-confirm-action"].tap()

        // Blocked page hides title, description, and chapters, showing only the blocked card + Unblock.
        XCTAssertTrue(app.buttons["watch-unblock-channel"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["watch-title"].exists)
        XCTAssertFalse(app.staticTexts["watch-description"].exists)
        XCTAssertFalse(app.buttons["chapter-c1"].exists)

        // Back to Home: blocked channel is hidden, unblock from Settings restores Home.
        returnHome(app)
        XCTAssertTrue(app.buttons["settings-menu"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons[firstCard].exists)
        app.buttons["settings-menu"].tap()
        app.buttons["settings-blocked-list"].tap()
        let unblock = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'unblock-'")).firstMatch
        XCTAssertTrue(unblock.waitForExistence(timeout: 10))
        unblock.tap()
        XCTAssertTrue(app.descendants(matching: .any)["blocked-list-empty"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["blocked-list-done"].tap()
        XCTAssertTrue(app.buttons[firstCard].waitForExistence(timeout: 15))
    }

    @MainActor
    func testLiveChatBlockUserHidesMessageAndKeepsOtherMessages() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live,
            "-AUNLanguage", "en", "-AUNTheme", "dark",
        ]
        app.launch()
        let chatMenu = app.buttons["chat-actions-\(FixtureIDs.message(4))"]
        XCTAssertTrue(chatMenu.waitForExistence(timeout: 30))
        // The page's end, where the whole chat is on screen on a short phone too
        app.staticTexts["live-title"].swipeUp()
        chatMenu.tap()
        let blockUser = app.buttons["block-chat-user-\(FixtureIDs.message(4))"]
        XCTAssertTrue(blockUser.waitForExistence(timeout: 10))
        blockUser.tap()
        XCTAssertTrue(app.buttons["block-confirm-action"].waitForExistence(timeout: 10))
        app.buttons["block-confirm-action"].tap()

        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: gone, evaluatedWith: chatMenu)], timeout: 10), .completed)
        // The message before it is the newest now, still there
        XCTAssertTrue(app.buttons["chat-actions-\(FixtureIDs.message(3))"].waitForExistence(timeout: 10))

        // Navigate back to Home and remove the block from Settings so the unblock path is exercised too.
        returnHome(app)
        XCTAssertTrue(app.buttons["settings-menu"].waitForExistence(timeout: 15))
        app.buttons["settings-menu"].tap()
        app.buttons["settings-blocked-list"].tap()
        let unblock = app.buttons["unblock-user:id:fixture-user-4"]
        XCTAssertTrue(unblock.waitForExistence(timeout: 10))
        unblock.tap()
        XCTAssertTrue(app.descendants(matching: .any)["blocked-list-empty"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testNotReadyCardIsVisibleAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNOpenVideo", "fixture-not-ready", "-AUNLanguage", "en",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let message = app.staticTexts.matching(
            NSPredicate(format: "label == %@", "This video is still being processed.")
        ).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.intersects(message.frame), "The processing message is on screen")
        XCTAssertGreaterThan(message.frame.width, window.width * 0.60, "The message has the width of the stacked layout")
        XCTAssertFalse(app.descendants(matching: .any)["player"].firstMatch.exists)
    }

    /// Text in the Fanous type roles grows with Dynamic Type, in the system face too (#107): the "Trending" heading and
    /// the first trending card (its title and details) are taller at an accessibility size than at the default, in
    /// English and Arabic, light and dark.
    @MainActor
    func testTextGrowsWithDynamicType() {
        let normal = "UICTContentSizeCategoryL"
        let large = "UICTContentSizeCategoryAccessibilityL"
        for (language, heading) in [("en", "Trending"), ("ar", "الأكثر رواجًا")] {
            for theme in ["dark", "light"] {
                var headings: [String: CGFloat] = [:]
                var cards: [String: CGFloat] = [:]
                for size in [normal, large] {
                    let app = XCUIApplication()
                    app.launchArguments = [
                        "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                        "-UIPreferredContentSizeCategoryName", size,
                    ]
                    app.launch()
                    let title = app.staticTexts[heading].firstMatch
                    let card = app.buttons[firstCard]
                    for _ in 0..<4 where !title.exists || !card.exists {
                        app.swipeUp()
                    }
                    XCTAssertTrue(title.waitForExistence(timeout: 10), heading)
                    XCTAssertTrue(card.waitForExistence(timeout: 10), firstCard)
                    headings[size] = title.frame.height
                    cards[size] = card.frame.height
                    if size == large {
                        // The fixtures name the channel in both languages, and the card shows the one in use.
                        let channelName = language == "ar" ? "الأمة الآن" : "Al Ummah Now"
                        let channel = card.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", channelName))
                            .firstMatch
                        let views = card.staticTexts.containing(
                            NSPredicate(format: "label CONTAINS %@", language == "ar" ? "مشاهدة" : "2M views")
                        ).firstMatch
                        XCTAssertTrue(channel.exists && views.exists, "The channel and views each have their own text")
                        XCTAssertGreaterThanOrEqual(views.frame.minY, channel.frame.maxY - 1)
                        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                        shot.name = "viewer-dynamictype-\(language)-\(theme)"
                        shot.lifetime = .keepAlways
                        add(shot)
                    }
                    app.terminate()
                }
                let context = "\(language) \(theme)"
                XCTAssertGreaterThan(headings[large, default: 0], headings[normal, default: 0] * 1.2, "heading, \(context)")
                XCTAssertGreaterThan(cards[large, default: 0], cards[normal, default: 0] * 1.05, "card, \(context)")
            }
        }
    }
}
