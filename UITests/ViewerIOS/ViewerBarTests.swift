import XCTest

/// The phone's bar, and iPad's menu, as a viewer uses them.
final class ViewerBarTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @MainActor private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            ["-AUNUseFixtures", "YES", "-AUNFixturePlayable", "YES", "-AUNLanguage", language] + extra
        app.launch()
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor func testFiveButtonsForAGuestAndForAnAccount() throws {
        try XCTSkipUnless(isPhone, "iPad has the menu")
        for (language, names) in [
            ("en", ["Home", "Shorts", "Subscriptions", "You", "More"]),
            ("ar", ["الرئيسية", "المقاطع القصيرة", "الاشتراكات", "أنت", "المزيد"]),
        ] {
            for account in ["NO", "YES"] {
                let app = launch(language, ["-AUNFixtureSignedIn", account])
                let bar = app.tabBars.firstMatch
                XCTAssertTrue(bar.waitForExistence(timeout: 30))
                let places = names.map { bar.buttons[$0].frame.midX }
                XCTAssertEqual(places, language == "en" ? places.sorted() : places.sorted(by: >), "\(names)")
                XCTAssertEqual(Set(places).count, 5)
                for (name, page) in zip(names[2...3], ["subscriptions", "you"]) {
                    bar.buttons[name].tap()
                    // A guest signs in on the page itself: nothing opens over it.
                    if account == "NO" {
                        XCTAssertTrue(element(app, "page-sign-in").waitForExistence(timeout: 10), page)
                        XCTAssertTrue(bar.buttons[name].isSelected)
                    } else {
                        XCTAssertTrue(
                            app.navigationBars[page == "you" ? names[3] : names[2]].waitForExistence(timeout: 10)
                                || element(app, "library").exists, page)
                        XCTAssertFalse(element(app, "page-sign-in").exists)
                    }
                    XCTAssertTrue(element(app, "search-button").exists, page)
                }
                app.terminate()
            }
        }
    }

    @MainActor func testExploreIsFirstInMoreAndHomeAndSearchLinkToIt() throws {
        try XCTSkipUnless(isPhone, "iPad has the menu")
        let app = launch("en")
        app.tabBars.buttons["More"].tap()
        let explore = element(app, "more-explore")
        XCTAssertTrue(explore.waitForExistence(timeout: 15))
        XCTAssertFalse(app.collectionViews.buttons["Shorts"].exists, "Shorts is in the bar")
        for row in app.collectionViews.firstMatch.buttons.allElementsBoundByIndex where row.exists {
            XCTAssertGreaterThanOrEqual(row.frame.minY, explore.frame.minY)
        }
        explore.tap()
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["More"].isSelected)
        app.tabBars.buttons["Home"].tap()
        element(app, "search-button").tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        element(app, "search-explore").tap()
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 15))
    }

    @MainActor func testAnAppOpenedOnExploreShowsIt() {
        let app = launch("en", ["-AUNReviewDestination", "explore"])
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 30))
        if isPhone { XCTAssertTrue(app.tabBars.buttons["More"].isSelected) }
    }

    /// Shorts opens the player at the newest without Back, and pressing it again goes back to the newest.
    @MainActor func testShortsOpensThePlayerAtTheNewest() {
        let app = launch("en")
        let shorts = isPhone ? app.tabBars.buttons["Shorts"] : element(app, "section-shorts")
        if !isPhone, !shorts.waitForExistence(timeout: 5) { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(shorts.waitForExistence(timeout: 15))
        shorts.tap()
        XCTAssertTrue(element(app, "viewer-short-player").waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
        let player = element(app, "viewer-short-player")
        player.swipeUp()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForNonExistence(timeout: 10))
        shorts.tap()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 10))
    }

    /// A link opens the tall player with the bar under it; a tap pauses, More ends the column, and Back leads home.
    @MainActor func testALinkedShortPlaysAboveTheBarAndBackLeadsHome() throws {
        try XCTSkipUnless(isPhone)
        let app = launch("en", ["-AUNOpenShort", "fixture-5"])
        let player = element(app, "viewer-short-player")
        XCTAssertTrue(player.waitForExistence(timeout: 30))
        XCTAssertTrue(app.tabBars.buttons["Shorts"].isSelected)
        let share = element(app, "viewer-short-share")
        let more = element(app, "viewer-short-more")
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        XCTAssertGreaterThan(more.frame.minY, share.frame.minY)
        XCTAssertLessThanOrEqual(more.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)
        expectation(for: NSPredicate(format: "label == 'Pause'"), evaluatedWith: player)
        waitForExpectations(timeout: 20)
        player.tap()
        expectation(for: NSPredicate(format: "label == 'Play'"), evaluatedWith: player)
        waitForExpectations(timeout: 10)
        element(app, "viewer-short-back").tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
    }

    /// On iPad it opens over Home beside the menu, which marks Shorts, and Home closes it.
    @MainActor func testALinkedShortOpensBesideTheMenu() throws {
        try XCTSkipIf(isPhone, "The phone has the bar")
        let app = launch("en", ["-AUNOpenShort", "fixture-5"])
        let player = element(app, "viewer-short-player")
        XCTAssertTrue(player.waitForExistence(timeout: 30), app.debugDescription)
        let home = element(app, "section-home")
        if !home.waitForExistence(timeout: 5) { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        XCTAssertTrue(player.exists)
        home.tap()
        XCTAssertTrue(player.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 15))
    }

    /// A normal video link whose video is a Short, too.
    @MainActor func testAVideoPageOfAShortBecomesTheTallPlayer() {
        let app = launch("en", ["-AUNOpenVideo", "fixture-5"])
        XCTAssertTrue(element(app, "viewer-short-player").waitForExistence(timeout: 30))
        XCTAssertFalse(element(app, "watch-title").exists)
    }

    /// A channel's Shorts open in the player, and Back returns to that tab of the channel.
    @MainActor func testAChannelsShortReturnsToTheChannel() throws {
        try XCTSkipUnless(isPhone)
        let app = launch("en", ["-AUNOpenChannel", "fixture-channel"])
        let tab = element(app, "viewer-channel-tab-shorts")
        if !tab.waitForExistence(timeout: 20) {
            element(app, "viewer-channel-tab-more").tap()
            app.buttons["Shorts"].firstMatch.tap()
        } else {
            tab.tap()
        }
        let card = element(app, "short-card-fixture-5")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        XCTAssertTrue(element(app, "viewer-short-player").waitForExistence(timeout: 20))
        element(app, "viewer-short-back").tap()
        XCTAssertTrue(card.waitForExistence(timeout: 15))
    }

    /// Comments opens with the description and Watch later above the comments, and no channel picture is in the player.
    @MainActor func testTheDescriptionStandsAboveTheComments() {
        let app = launch("en", ["-AUNOpenShort", "fixture-4"])
        XCTAssertTrue(element(app, "viewer-short-comments").waitForExistence(timeout: 30), app.debugDescription)
        element(app, "viewer-short-comments").tap()
        let description = element(app, "short-description")
        let later = element(app, "short-watch-later")
        XCTAssertTrue(description.waitForExistence(timeout: 15))
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        XCTAssertLessThan(description.frame.minY, later.frame.minY)
        // The same comments as on a video's page: also to write.
        let field = element(app, "comment-field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertLessThan(later.frame.minY, field.frame.minY)
    }

    /// A guest blocks from More: the player goes on, and this channel's Shorts are gone.
    @MainActor func testBlockingFromMoreLeavesTheShort() throws {
        try XCTSkipUnless(isPhone)
        let app = launch("en", ["-AUNOpenShort", "fixture-5"])
        let title = app.staticTexts["Ramadan reminders"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        element(app, "viewer-short-more").tap()
        XCTAssertTrue(element(app, "report-video").waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "There is nothing to write")
        element(app, "block-channel").tap()
        let confirm = element(app, "block-confirm-action")
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 15))
    }

    /// A Short that is gone says so in the video's place, and a swipe goes on through the newest ones.
    @MainActor func testAShortThatIsGoneSaysSoAndSwipesGoOn() {
        let app = launch("en", ["-AUNFixtureShorts", "12", "-AUNOpenShort", "gone"])
        let text = app.staticTexts["This Short did not load. It may have been removed, or the connection was lost."].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), app.debugDescription)
        let again = app.buttons["Try again"].firstMatch
        XCTAssertTrue(again.isHittable)
        again.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        element(app, "viewer-short-player").swipeUp()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(text.exists)
    }

    /// Pages with blocked channels alone: the player says so after five, and the next swipe goes on from there.
    @MainActor func testNothingNewYetAndTheNextSwipeGoesOn() {
        let app = launch("en", ["-AUNFixtureShorts", "blocked", "-AUNOpenShort", "fixture-4"])
        let title = element(app, "viewer-short-title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), app.debugDescription)
        let first = title.label
        let player = element(app, "viewer-short-player")
        let note = app.staticTexts["Nothing new yet. Swipe up to keep looking."].firstMatch
        XCTAssertFalse(note.exists)
        player.swipeUp()
        XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(title.label, first)
        player.swipeUp()
        XCTAssertTrue(note.waitForNonExistence(timeout: 15))
        expectation(for: NSPredicate(format: "label != %@", first), evaluatedWith: title)
        waitForExpectations(timeout: 15)
    }

    /// Pressed over a Short that was opened inside Shorts: the newest stands in its place, without Back.
    @MainActor func testShortsPressedAgainReplacesAnOpenedShort() throws {
        try XCTSkipUnless(isPhone)
        let app = launch("en", ["-AUNOpenShort", "fixture-4"])
        XCTAssertTrue(element(app, "viewer-short-back").waitForExistence(timeout: 30))
        app.tabBars.buttons["Shorts"].tap()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(element(app, "viewer-short-back").exists)
    }

    /// A Short on its way says that, not that it was removed, and a swipe goes on.
    @MainActor func testAShortBeingProcessedSaysSo() {
        let app = launch("en", ["-AUNFixtureShorts", "12", "-AUNOpenShort", "fixture-not-ready"])
        let text = app.staticTexts["This video is still being processed."].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.buttons["Try again"].firstMatch.isHittable)
        element(app, "viewer-short-player").swipeUp()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    }

    /// With the phone on its side every button is whole and on its own, in one row at the top without counts.
    @MainActor func testOnItsSideTheButtonsKeepClearOfEachOther() throws {
        try XCTSkipUnless(isPhone)
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNOpenShort", "fixture-4"])
            let more = element(app, "viewer-short-more")
            XCTAssertTrue(more.waitForExistence(timeout: 30), app.debugDescription)
            XCUIDevice.shared.orientation = .landscapeLeft
            defer { XCUIDevice.shared.orientation = .portrait }
            expectation(for: NSPredicate { _, _ in app.frame.width > app.frame.height }, evaluatedWith: app)
            waitForExpectations(timeout: 10)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            let names = [
                "viewer-short-back", "search-button", "viewer-short-title", "viewer-short-like", "viewer-short-comments",
                "viewer-short-share", "viewer-short-more", "player-scrubber", "film-airplay",
            ]
            let bar = app.tabBars.firstMatch.frame
            let shown = names.map { ($0, element(app, $0)) }.filter { $0.1.exists }
            let search = element(app, "search-button").frame
            for name in ["viewer-short-back"] + names[3...6] {
                let frame = element(app, name).frame
                XCTAssertEqual(frame.midY, search.midY, accuracy: 2, "\(language) \(name)")
                XCTAssertEqual(frame.height, search.height, accuracy: 2, "\(language) \(name) has a count")
            }
            for name in names { XCTAssertTrue(shown.contains { $0.0 == name }, "\(language) \(name)") }
            for (index, (name, button)) in shown.enumerated() {
                XCTAssertTrue(app.frame.contains(button.frame), "\(language) \(name) leaves the screen: \(button.frame)")
                if bar.minY > app.frame.midY {
                    XCTAssertLessThanOrEqual(button.frame.maxY, bar.minY + 1, "\(language) \(name) is under the bar")
                }
                for (other, second) in shown.dropFirst(index + 1) {
                    let shared = button.frame.intersection(second.frame)
                    XCTAssertTrue(
                        shared.isNull || shared.width < 1 || shared.height < 1, "\(language) \(name) and \(other): \(shared)")
                }
            }
            app.terminate()
        }
    }
}
