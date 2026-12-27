import XCTest

/// Review frames of the notification list, the post a notification opens with its comments, and a post that is not there.
@MainActor
enum ViewerPostPageFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        func shot(_ index: Int, _ name: String) -> StoreScreenshot.Shot {
            .init(language: language, theme: theme, index: index, name: name)
        }

        let list = ["-AUNFixtureNotifications", "YES"]
        #if os(macOS)
            // The page behind the list does not scroll, so the window ends between its rows.
            let app = StoreScreenshot.launch(
                language, theme,
                extra: list + [
                    "-AUNFixtureSignedIn", "YES", "-AUNWatchWindowHeight", "800",
                    "-AUNWindowHeight", "\(Int(StoreScreenshot.viewerTrendingHeight))",
                ])
        #else
            let app = launch(language, theme, list)
        #endif
        ViewerNavigationFrames.open(app.buttons["notifications-bell"].firstMatch, in: app)
        let row = app.descendants(matching: .any)["notification-fixture-newPost"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription)
        StoreScreenshot.capture(app, test, shot(90, "notifications"))
        ViewerNavigationFrames.open(row, in: app)
        XCTAssertTrue(
            app.descendants(matching: .any)["post-post-2"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["comments-count"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        StoreScreenshot.capture(app, test, shot(91, "post"))
        app.terminate()

        let missing = launch(language, theme, ["-AUNOpenPost", "not-there"])
        XCTAssertTrue(
            missing.descendants(matching: .any)["post-not-found"].firstMatch.waitForExistence(timeout: 30),
            missing.debugDescription)
        StoreScreenshot.capture(missing, test, shot(92, "post-not-found"))
        missing.terminate()
    }

    private static func launch(_ language: String, _ theme: String, _ extra: [String]) -> XCUIApplication {
        #if os(macOS)
            let window = ["-AUNWindowWidth", "900", "-AUNWindowHeight", "800", "-AUNWatchWindowHeight", "800"]
        #else
            let window: [String] = []
        #endif
        return StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"] + extra + window)
    }
}
