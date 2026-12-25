import XCTest

/// The two pages that hold only a player, Shorts and a playlist's "Play all", on the theme's page colour (#280).
@MainActor
enum ViewerPlayerPageFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let shorts = openShorts(language, theme)
        StoreScreenshot.capture(shorts, test, .init(language: language, theme: theme, index: 72, name: "shorts-page"))
        #if !os(iOS)
            // The Mac and Apple TV step with two buttons: a full click size, on the screen.
            let step = shorts.buttons["viewer-short-next"].firstMatch.frame
            XCTAssertGreaterThanOrEqual(step.height, 44)
            XCTAssertTrue(shorts.windows.firstMatch.frame.contains(step), "\(step)")
        #endif
        #if os(tvOS)
            let picture = shorts.buttons["viewer-short-channel"].firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 15), shorts.debugDescription)
            // Its accessibility frame is smaller than what is drawn, so this measures from its middle to the Share icon:
            // half the picture and the 12 points between them.
            let share = shorts.buttons["square.and.arrow.up"].firstMatch.frame
            XCTAssertGreaterThanOrEqual(picture.frame.midY - share.maxY, 12 + 35, "as large as the icons above it")
        #endif
        #if !os(iOS)
            ViewerNavigationFrames.open(shorts.buttons["viewer-short-next"].firstMatch, in: shorts)
            let back = shorts.buttons["viewer-short-previous"].firstMatch
            let steppedOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: back)
            XCTAssertEqual(XCTWaiter().wait(for: [steppedOn], timeout: 15), .completed, "the second Short")
        #endif
        shorts.terminate()

        let playlist = openPlaylistPlayer(language, theme)
        StoreScreenshot.capture(playlist, test, .init(language: language, theme: theme, index: 73, name: "playlist-player"))
        #if os(iOS)
            XCUIDevice.shared.orientation = .landscapeLeft
            StoreScreenshot.capture(
                playlist, test, .init(language: language, theme: theme, index: 75, name: "playlist-player-landscape"))
            XCUIDevice.shared.orientation = .portrait
        #endif
        playlist.terminate()

        // A Short in a playlist: a tall box, no higher than the screen leaves room for.
        let short = openPlaylistPlayer(language, theme, extra: ["-AUNFixturePlaylistShort", "YES"])
        StoreScreenshot.capture(short, test, .init(language: language, theme: theme, index: 74, name: "playlist-short"))
        // The Mac gives a text's words as its value.
        let title = short.staticTexts["playlist-player-title"].firstMatch
        let words = [title.label, title.value as? String ?? ""]
        XCTAssertTrue(
            words.contains(language == "ar" ? "تذكيرات رمضان" : "Ramadan reminders"), "still the Short: \(words)")
        // The next button answers a tap, a click and the Apple TV remote.
        ViewerNavigationFrames.open(short.buttons["playlist-player-next"].firstMatch, in: short)
        let previous = short.buttons["playlist-player-previous"].firstMatch
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: previous)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 15), .completed, "the second video")
        short.terminate()
    }

    static func openShorts(_ language: String, _ theme: String) -> XCUIApplication {
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNReviewDestination", "more"])
        ViewerNavigationFrames.open(app.buttons[language == "ar" ? "المقاطع القصيرة" : "Shorts"].firstMatch, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 30),
            app.debugDescription)
        return app
    }

    static func openPlaylistPlayer(_ language: String, _ theme: String, extra: [String] = []) -> XCUIApplication {
        let title = language == "ar" ? "مرئيات مختارة" : "Selected videos"
        let app = StoreScreenshot.launch(
            language, theme, extra: ["-AUNReviewDestination", "search", "-AUNReviewQuery", title] + extra)
        ViewerNavigationFrames.open(app.buttons[title].firstMatch, in: app)
        ViewerNavigationFrames.open(app.buttons["viewer-playlist-play-all"].firstMatch, in: app)
        XCTAssertTrue(
            app.staticTexts["playlist-player-title"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        return app
    }
}
