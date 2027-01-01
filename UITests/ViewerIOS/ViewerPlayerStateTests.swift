import XCTest

/// What the tall player keeps and stops while something around it changes.
final class ViewerPlayerStateTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    override func tearDown() {
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @MainActor private func launch(_ extra: [String], language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AUNUseFixtures", "YES", "-AUNFixturePlayable", "YES", "-AUNLanguage", language] + extra
        app.launch()
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor private func expect(_ element: XCUIElement, _ format: String, _ value: String, timeout: TimeInterval = 20) {
        let holds = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, value), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [holds], timeout: timeout), .completed, "\(format) \(value): \(element)")
    }

    /// The account's list answers after the Short has started: the video stops, and Unblock starts it again.
    @MainActor func testABlockThatArrivesLateStopsTheShort() {
        let app = launch(["-AUNFixtureSignedIn", "YES", "-AUNFixtureBlocks", "late", "-AUNOpenShort", "fixture-4"])
        let player = element(app, "viewer-short-player")
        XCTAssertTrue(player.waitForExistence(timeout: 30), app.debugDescription)
        expect(player, "label == %@", "Pause")
        let card = element(app, "short-channel-blocked")
        XCTAssertTrue(card.waitForExistence(timeout: 40), app.debugDescription)
        expect(player, "label == %@", "Play")
        XCTAssertFalse(element(app, "viewer-short-more").exists)
        element(app, "short-unblock-channel").tap()
        XCTAssertTrue(element(app, "viewer-short-title").waitForExistence(timeout: 20), app.debugDescription)
        expect(player, "label == %@", "Pause")
        XCTAssertFalse(card.exists)
    }

    /// The window becomes wide and narrow again: the same Short, with Comments open and what is written there.
    @MainActor func testAnotherLayoutKeepsTheShortAndTheOpenComments() throws {
        try XCTSkipIf(isPhone, "A phone keeps its bar")
        let app = launch([
            "-AUNNarrowUpright", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureShorts", "12", "-AUNOpenShort", "fixture-5",
        ])
        let bar = app.tabBars.buttons["Shorts"]
        XCTAssertTrue(bar.waitForExistence(timeout: 30), app.debugDescription)
        let title = element(app, "viewer-short-title")
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        let first = title.label
        element(app, "viewer-short-player").swipeUp()
        expect(title, "label != %@", first)
        let second = title.label
        let comments = element(app, "viewer-short-comments")
        XCTAssertTrue(comments.waitForExistence(timeout: 15))
        comments.tap()
        XCTAssertTrue(element(app, "comment-field").waitForExistence(timeout: 15), app.debugDescription)
        // The box around it has the same name.
        let box = app.textViews["comment-field"].firstMatch
        let field = box.exists ? box : app.textFields["comment-field"].firstMatch
        field.tap()
        field.typeText("A useful lesson")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(bar.waitForNonExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        expect(field, "value == %@", "A useful lesson")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(bar.waitForExistence(timeout: 20), app.debugDescription)
        expect(field, "value == %@", "A useful lesson")
        XCTAssertEqual(title.label, second)
    }

    /// A Short over Home beside the menu becomes the bar's Shorts with its likes, and Back still leads Home.
    @MainActor func testAShortBesideTheMenuGoesOnAboveTheBar() throws {
        try XCTSkipIf(isPhone, "A phone keeps its bar")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch([
            "-AUNNarrowUpright", "YES", "-AUNFixtureSignedIn", "YES", "-AUNFixtureShorts", "12", "-AUNOpenShort", "fixture-4",
        ])
        let title = element(app, "viewer-short-title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.tabBars.buttons["Shorts"].exists)
        let first = title.label
        element(app, "viewer-short-player").swipeUp()
        expect(title, "label != %@", first)
        let second = title.label
        let like = element(app, "viewer-short-like")
        expect(like, "value != %@", "")
        let before = like.value as? String ?? ""
        like.tap()
        expect(like, "value != %@", before)
        let liked = like.value as? String ?? ""
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.tabBars.buttons["Shorts"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.tabBars.buttons["Shorts"].isSelected)
        XCTAssertEqual(title.label, second)
        XCTAssertEqual(like.value as? String, liked)
        element(app, "viewer-short-back").tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 15))
    }

    /// The timeline and AirPlay stand under everything else, on the picture.
    @MainActor func testTheTimelineAndAirPlayStandAlongTheBottom() {
        for language in ["en", "ar"] {
            let app = launch(["-AUNOpenShort", "fixture-4"], language: language)
            let line = element(app, "player-scrubber")
            XCTAssertTrue(line.waitForExistence(timeout: 30), app.debugDescription)
            let airplay = element(app, "film-airplay")
            XCTAssertTrue(airplay.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertGreaterThan(line.frame.width, 120)
            XCTAssertEqual(line.frame.midY, airplay.frame.midY, accuracy: 24)
            if isPhone {
                for id in ["viewer-short-title", "viewer-short-more"] {
                    XCTAssertLessThanOrEqual(element(app, id).frame.maxY, airplay.frame.minY + 1, "\(language) \(id)")
                }
                XCTAssertLessThanOrEqual(airplay.frame.maxY, app.tabBars.firstMatch.frame.minY + 1, language)
            }
            app.terminate()
        }
    }

    /// Far down the list of all Shorts, which came in several pages: Back is at the card that was opened.
    @MainActor func testBackReturnsFarDownTheList() {
        let app = launch(["-AUNFixtureShorts", "70"])
        ViewerShortsFrames.scroll(app, to: app.buttons["short-card-fixture-5"].firstMatch)
        app.buttons["shorts-see-all"].firstMatch.tap()
        XCTAssertTrue(element(app, "shorts-list").waitForExistence(timeout: 20))
        // The third page starts after the fortieth.
        let card = app.buttons["short-card-fixture-short-47"].firstMatch
        for _ in 0..<40 where !(card.exists && card.isHittable) { app.swipeUp() }
        XCTAssertTrue(card.isHittable, app.debugDescription)
        // The fling has ended.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let place = card.frame
        card.tap()
        let player = element(app, "viewer-short-player")
        XCTAssertTrue(player.waitForExistence(timeout: 20))
        player.swipeUp()
        if isPhone {
            element(app, "viewer-short-back").tap()
        } else {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
        }
        XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(card.frame.minY, place.minY, accuracy: 4)
    }

    /// On a Short made for kids the channel is a name, not a way out of the video.
    @MainActor func testAKidsShortNamesItsChannelWithoutALink() {
        let app = launch(["-AUNFixtureCollaborations", "kids", "-AUNOpenShort", "fixture-4"])
        XCTAssertTrue(element(app, "viewer-short-more").waitForExistence(timeout: 30), app.debugDescription)
        // The channel is read after the video.
        XCTAssertFalse(element(app, "viewer-short-channel").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Al Ummah Now"].firstMatch.exists, app.debugDescription)
    }
}
