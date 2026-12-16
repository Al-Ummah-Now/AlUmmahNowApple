import XCTest

/// Share for the channel (identity menu) and for playlists (each shareable row and the playlist's own screen), on
/// fixtures. The links are the ones the web's Share copies (AUNCoreBridge `StudioShareLinksTests`).
final class StudioShareUITests: XCTestCase {
    @MainActor
    func testArabicShareChannelAndPlaylists() {
        continueAfterFailure = false
        let app = ShareSteps.launch("ar", "dark")
        ShareSteps.openPlaylists(app, content: "المحتوى")

        // The public playlist can be shared; the private one has no Share, as on the web.
        let share = app.buttons["playlists.share.fixture-playlist-1"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        XCTAssertEqual(share.label.filter { !"\u{2066}\u{2067}\u{2068}\u{2069}".contains($0) }, "مشاركة سلسلة التفسير")
        XCTAssertTrue(app.buttons["playlists.row.fixture-playlist-2"].exists)
        XCTAssertFalse(app.buttons["playlists.share.fixture-playlist-2"].exists)

        app.buttons["playlists.row.fixture-playlist-1"].tap()
        let toolbarShare = app.buttons["playlist.share"]
        XCTAssertTrue(toolbarShare.waitForExistence(timeout: 10))
        XCTAssertEqual(toolbarShare.label, "مشاركة")

        app.terminate()
        let again = ShareSteps.launch("ar", "dark")
        ShareSteps.openIdentityMenu(again)
        let channel = again.channelShareMenuItem
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        XCTAssertEqual(channel.label, "مشاركة القناة")
    }
}

/// The steps to the Share buttons, shared by the Arabic test and the review frames in `StoreScreenshots`.
enum ShareSteps {
    @MainActor
    static func launch(_ language: String, _ theme: String, scrollTo: String? = nil) -> XCUIApplication {
        let target = scrollTo.map { ["-AUNScrollTo", $0] } ?? []
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"] + target)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "account-button").firstMatch.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    static func openPlaylists(_ app: XCUIApplication, content: String) {
        let candidates = [app.tabBars.buttons[content], app.buttons[content].firstMatch, app.cells[content].firstMatch]
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let tab = candidates.first(where: { $0.exists && $0.isHittable }) {
                tab.tap()
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        let entry = app.buttons["content-playlists"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
    }

    @MainActor
    static func openIdentityMenu(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any).matching(identifier: "account-button").firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        // The menu is built when it opens: wait until the channel has loaded (the card then names it), or the menu
        // has no channel and so no Share.
        let channelLoaded = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Al Ummah Now", "الأمة الآن")
        let loaded = XCTNSPredicateExpectation(predicate: channelLoaded, object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 30), .completed, button.value as? String ?? "")
        button.tap()
    }

    /// Review frames (`AUN_REVIEW_SHOTS=1`): Playlists, a playlist and the identity menu, from frame `first` on.
    @MainActor
    /// `playlistScroll` lands Choose videos so its rows end whole at the Add bar (StoreScreenshots' `Scroll`).
    static func captureFrames(_ test: XCTestCase, language: String, theme: String, first: Int, playlistScroll: String? = nil) {
        let content = ["en": "Content", "ar": "المحتوى"]
        let app = launch(language, theme, scrollTo: playlistScroll)
        openPlaylists(app, content: content[language] ?? "Content")
        XCTAssertTrue(app.buttons["playlists.share.fixture-playlist-1"].waitForExistence(timeout: 10))
        StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: first, name: "share-playlists"))
        app.buttons["playlists.row.fixture-playlist-1"].tap()
        XCTAssertTrue(app.buttons["playlist.share"].waitForExistence(timeout: 10))
        StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: first + 1, name: "share-playlist"))
        app.terminate()

        let menu = launch(language, theme)
        openIdentityMenu(menu)
        XCTAssertTrue(menu.channelShareMenuItem.waitForExistence(timeout: 10))
        StoreScreenshot.capture(menu, test, .init(language: language, theme: theme, index: first + 2, name: "share-channel"))
        menu.terminate()
    }
}
