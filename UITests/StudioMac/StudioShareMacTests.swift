import XCTest

/// Share for the channel (the sidebar's identity menu) and for playlists (each shareable row and the playlist's own
/// screen) in Studio for Mac, on fixtures. Arabic always; window frames for review in both languages and themes.
final class StudioShareMacTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testArabicShareChannelAndPlaylists() {
        let app = launch("ar", "dark")
        openPlaylists(app)
        let share = element(app, "playlists.share.fixture-playlist-1")
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        XCTAssertFalse(element(app, "playlists.share.fixture-playlist-2").exists)
        element(app, "playlists.row.fixture-playlist-1").click()
        XCTAssertTrue(playlistShare(app).waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()

        let menu = launch("ar", "dark")
        openIdentityMenu(menu)
        // On macOS 27 an open identity menu is not in the app's accessibility tree (see StudioSmokeTests), so its
        // items can only be checked where the tree has them. The item is the same SwiftUI view the iOS UI test checks
        // in Arabic (ChannelShareMenuItem), and the review frame below shows it.
        let channel = channelShare(menu)
        if channel.waitForExistence(timeout: 3) {
            XCTAssertEqual(channel.title.isEmpty ? channel.label : channel.title, "مشاركة القناة")
        }
        menu.typeKey(.escape, modifierFlags: [])
    }

    /// The Playlists sheet has a visible Close (a Mac sheet draws no cancellation toolbar item, so Esc was the only
    /// way out), and it closes the sheet.
    @MainActor
    func testArabicPlaylistsSheetHasAVisibleClose() {
        let app = launch("ar", "dark")
        openPlaylists(app)
        XCTAssertTrue(element(app, "playlists.row.fixture-playlist-1").waitForExistence(timeout: 15))
        let close = element(app, "playlists.close")
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.title.isEmpty ? close.label : close.title, "إغلاق")
        close.click()
        let row = element(app, "playlists.row.fixture-playlist-1")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
        XCTAssertTrue(element(app, "content-playlists").isHittable)
    }

    /// Frames for review (CI keeps them in the studio-screens artifact): Playlists, a playlist and the identity menu,
    /// in each language and theme.
    @MainActor
    func testShareReviewFrames() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch(language, theme)
                openPlaylists(app)
                XCTAssertTrue(element(app, "playlists.share.fixture-playlist-1").waitForExistence(timeout: 15))
                keep(app, "mac_\(language)_\(theme)_01_share-playlists", screen: false)
                element(app, "playlists.row.fixture-playlist-1").click()
                XCTAssertTrue(playlistShare(app).waitForExistence(timeout: 15), app.debugDescription)
                keep(app, "mac_\(language)_\(theme)_02_share-playlist", screen: false)
                app.terminate()

                let menu = launch(language, theme)
                openIdentityMenu(menu)
                // The open menu is not in the accessibility tree on macOS 27: the screen shot shows it.
                _ = channelShare(menu).waitForExistence(timeout: 3)
                // A menu is its own window: the screen holds both.
                keep(menu, "mac_\(language)_\(theme)_03_share-channel", screen: true)
                menu.typeKey(.escape, modifierFlags: [])
                menu.terminate()
            }
        }
    }

    @MainActor
    private func launch(_ language: String, _ theme: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
            "-AUNStudioSection", "content", "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(\(language))",
        ]
        app.launch()
        XCTAssertTrue(element(app, "account-button").waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func openPlaylists(_ app: XCUIApplication) {
        let entry = element(app, "content-playlists")
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.click()
    }

    @MainActor
    private func openIdentityMenu(_ app: XCUIApplication) {
        let button = element(app, "account-button")
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        // The menu is built when it opens: wait until the channel has loaded (the card then names it), or the menu
        // has no channel and so no Share.
        let channelLoaded = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "Al Ummah Now", "الأمة الآن")
        let loaded = XCTNSPredicateExpectation(predicate: channelLoaded, object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 30), .completed, button.value as? String ?? "")
        button.click()
    }

    /// The playlist screen's toolbar Share. A toolbar ShareLink may come through without its identifier, so it also
    /// matches the label (en and ar).
    @MainActor
    private func playlistShare(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'playlist.share' OR label IN {'Share', 'مشاركة'}")
        ).firstMatch
    }

    /// The identity menu's Share channel item, by identifier or label (en and ar), as on iOS.
    @MainActor
    private func channelShare(_ app: XCUIApplication) -> XCUIElement {
        let names = ["Share channel", "مشاركة القناة"]
        return app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'channel-share' OR label IN %@ OR title IN %@", names, names)
        ).firstMatch
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String, screen: Bool) {
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: screen ? XCUIScreen.main.screenshot() : app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
