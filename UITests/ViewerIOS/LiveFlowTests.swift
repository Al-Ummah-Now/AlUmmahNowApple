import XCTest

/// Live streams and premieres on fixtures (wiki E17). Off, the app is as it was.
final class LiveFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String] = ["-AUNFixtureLive", "YES"]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark"] + extra
        app.launch()
        return app
    }

    @MainActor
    func testNothingLiveShowsNoLiveRail() {
        let app = launch("en", [])
        XCTAssertTrue(app.buttons["video-card-trending-fixture-1"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["live-see-all"].exists)
    }

    @MainActor
    func testAChannelsPageShowsWhatIsLiveAndOpensIt() {
        let app = launch(
            "en", ["-AUNFixtureLive", "YES", "-AUNOpenChannel", "fixture-channel", "-AUNFixtureChannelLive", "live"])
        let now = app.descendants(matching: .any)["channel-live-now"].firstMatch
        XCTAssertTrue(now.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(now.label.contains("Live now"), now.label)
        now.tap()
        XCTAssertTrue(app.staticTexts["live-title"].waitForExistence(timeout: 20), app.debugDescription)
    }

    @MainActor
    func testAChannelWithNothingLiveHasNoLiveTab() {
        let app = launch("en", ["-AUNOpenChannel", "fixture-channel"])
        XCTAssertTrue(app.buttons["viewer-channel-tab-home"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["channel-live-now"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["viewer-channel-tab-live"].exists)
    }

    @MainActor
    func testOpensALiveStreamFromHomeWithItsChat() {
        let app = launch("en")
        let card = app.buttons["live-card-\(FixtureIDs.live)"]
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        XCTAssertTrue(app.staticTexts["live-title"].waitForExistence(timeout: 20))
        let message = app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(4))"]
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        // Reading only: the viewer has no account to write with
        XCTAssertEqual(app.textFields.count, 0)
    }

    /// The page's end leaves the chat's newest message above the floating tab bar (and the home indicator), in both
    /// languages; on a phone with room for it, it shows there without scrolling (the review frames).
    @MainActor
    func testNewestChatMessageClearsTheTabBar() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live])
            let title = app.staticTexts["live-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 30))
            let newest = app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(5))"].firstMatch
            XCTAssertTrue(newest.waitForExistence(timeout: 20))
            // To the page's end: the player and details scroll away, the chat stays where the page ends
            for _ in 0..<3 where title.isHittable { title.swipeUp() }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1.5)
            XCTAssertTrue(newest.isHittable, "\(language): the newest message is covered")
            let bar = app.tabBars.firstMatch
            if bar.exists, bar.frame.minY > app.frame.midY {
                XCTAssertLessThanOrEqual(
                    newest.frame.maxY, bar.frame.minY, "\(language): the newest message is under the tab bar")
            }
            XCTAssertLessThanOrEqual(newest.frame.maxY, app.frame.maxY, language)
            app.terminate()
        }
    }

    /// Signed in, the viewer's own message offers Remove only; confirmed, it is gone (the website's rule).
    @MainActor
    func testOwnChatMessageIsRemoved() {
        for language in ["en", "ar"] {
            let app = launch(
                language, ["-AUNFixtureSignedIn", "YES", "-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live])
            let title = app.staticTexts["live-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 30))
            let own = app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(5))"].firstMatch
            XCTAssertTrue(own.waitForExistence(timeout: 20))
            for _ in 0..<3 where title.isHittable { title.swipeUp() }
            let actions = app.descendants(matching: .any)["chat-actions-\(FixtureIDs.message(5))"].firstMatch
            XCTAssertTrue(actions.waitForExistence(timeout: 10), language)
            actions.tap()
            let remove = app.descendants(matching: .any)["remove-own-chat-\(FixtureIDs.message(5))"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 10), language)
            XCTAssertFalse(app.descendants(matching: .any)["block-chat-user-\(FixtureIDs.message(5))"].exists, language)
            XCTAssertFalse(app.descendants(matching: .any)["report-chat-\(FixtureIDs.message(5))"].exists, language)
            remove.tap()
            let confirm = app.alerts.buttons["remove-own-chat-confirm"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 10), language)
            confirm.tap()
            XCTAssertTrue(own.waitForNonExistence(timeout: 10), "\(language): the removed message is still there")
            // Someone else's message is still there
            XCTAssertTrue(
                app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(4))"].firstMatch.exists, language)
            app.terminate()
        }
    }

    @MainActor
    func testFiltersByEventInArabic() {
        let app = launch("ar")
        let all = app.buttons["live-see-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 30))
        all.tap()
        let filter = app.buttons["live-event-menu"]
        XCTAssertTrue(filter.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["live-card-\(FixtureIDs.live)"].waitForExistence(timeout: 10))
        filter.tap()
        let jumuah = app.buttons["الجمعة"].firstMatch
        XCTAssertTrue(jumuah.waitForExistence(timeout: 10))
        jumuah.tap()
        // The grid is lazy: filtered, the coming stream is the first on the screen
        XCTAssertTrue(app.buttons["live-card-\(FixtureIDs.coming)"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["live-card-\(FixtureIDs.live)"].exists)
    }

    @MainActor
    func testAPremiereCountsDownInArabicDigits() {
        let app = launch("ar", ["-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.premiere])
        let countdown = app.staticTexts["live-countdown"]
        XCTAssertTrue(countdown.waitForExistence(timeout: 30))
        XCTAssertNil(countdown.label.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789")))
    }
}
