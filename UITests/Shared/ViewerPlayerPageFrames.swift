import XCTest

/// The two pages that hold only a player, Shorts and a playlist's "Play all", on the theme's page colour (#280).
@MainActor
enum ViewerPlayerPageFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let shorts = openShorts(language, theme)
        StoreScreenshot.capture(shorts, test, .init(language: language, theme: theme, index: 72, name: "shorts-page"))
        shorts.terminate()

        let playlist = openPlaylistPlayer(language, theme)
        StoreScreenshot.capture(playlist, test, .init(language: language, theme: theme, index: 73, name: "playlist-player"))
        playlist.terminate()
    }

    static func openShorts(_ language: String, _ theme: String) -> XCUIApplication {
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNReviewDestination", "more"])
        ViewerNavigationFrames.open(app.buttons[language == "ar" ? "المقاطع القصيرة" : "Shorts"].firstMatch, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 30),
            app.debugDescription)
        return app
    }

    static func openPlaylistPlayer(_ language: String, _ theme: String) -> XCUIApplication {
        let title = language == "ar" ? "مرئيات مختارة" : "Selected videos"
        let app = StoreScreenshot.launch(
            language, theme, extra: ["-AUNReviewDestination", "search", "-AUNReviewQuery", title])
        ViewerNavigationFrames.open(app.buttons[title].firstMatch, in: app)
        ViewerNavigationFrames.open(app.buttons["viewer-playlist-play-all"].firstMatch, in: app)
        XCTAssertTrue(
            app.buttons[language == "ar" ? "المرئي التالي" : "Next video"].firstMatch.waitForExistence(timeout: 30),
            app.debugDescription)
        return app
    }
}
