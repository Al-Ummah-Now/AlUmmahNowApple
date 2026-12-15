import XCTest

/// Share for the channel (identity menu) and for playlists (each shareable row and the playlist's own screen), on
/// fixtures. The links are the ones the web's Share copies (AUNCoreBridge `StudioShareLinksTests`).
final class StudioShareUITests: XCTestCase {
    @MainActor
    func testArabicShareChannelAndPlaylists() {
        continueAfterFailure = false
        let app = launch("ar", "dark")
        openPlaylists(app, content: "المحتوى")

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
        let again = launch("ar", "dark")
        openIdentityMenu(again)
        let channel = again.buttons["channel-share"]
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        XCTAssertEqual(channel.label, "مشاركة القناة")
    }

    /// Review frames (`AUN_SHARE_REVIEW=1`, never in the store run): Playlists, a playlist and the identity menu, in
    /// each language and theme.
    @MainActor
    func testShareReviewFrames() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_SHARE_REVIEW"] == "1", "review frames only on request")
        continueAfterFailure = false
        let content = ["en": "Content", "ar": "المحتوى"]
        for language in StoreScreenshot.languages {
            for theme in ["dark", "light"] {
                let app = launch(language, theme)
                openPlaylists(app, content: content[language]!)
                XCTAssertTrue(app.buttons["playlists.share.fixture-playlist-1"].waitForExistence(timeout: 10))
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 1, name: "share-playlists"))
                app.buttons["playlists.row.fixture-playlist-1"].tap()
                XCTAssertTrue(app.buttons["playlist.share"].waitForExistence(timeout: 10))
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 2, name: "share-playlist"))
                app.terminate()

                let menu = launch(language, theme)
                openIdentityMenu(menu)
                XCTAssertTrue(menu.buttons["channel-share"].waitForExistence(timeout: 10))
                StoreScreenshot.capture(menu, self, .init(language: language, theme: theme, index: 3, name: "share-channel"))
                menu.terminate()
            }
        }
    }

    @MainActor
    private func launch(_ language: String, _ theme: String) -> XCUIApplication {
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"])
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "account-button").firstMatch.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func openPlaylists(_ app: XCUIApplication, content: String) {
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
    private func openIdentityMenu(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any).matching(identifier: "account-button").firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        // The menu is built when it opens: wait until the channel has loaded (the card then names it), or the menu
        // has no channel and so no Share.
        let channelLoaded = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Al Ummah Now", "الأمة الآن")
        let loaded = XCTNSPredicateExpectation(predicate: channelLoaded, object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 30), .completed, button.value as? String ?? "")
        button.tap()
    }
}
