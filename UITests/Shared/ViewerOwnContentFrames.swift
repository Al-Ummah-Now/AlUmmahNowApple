import XCTest

/// Review frames of the website's rule on own content: signed in as the fixture viewer (Maryam Siddiqui), her own
/// live-chat message has no menu (no Report or Block), and Khadija Haddad's opens with Report and Block.
@MainActor
enum ViewerOwnContentFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let app = StoreScreenshot.launch(
            language, theme,
            extra: ["-AUNFixtureSignedIn", "YES", "-AUNFixtureLive", "YES", "-AUNOpenLive", FixtureIDs.live])
        #if os(macOS)
            // The Mac opens on Home: open the stream from its card
            let card = app.buttons["live-card-\(FixtureIDs.live)"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 30), app.debugDescription)
            card.click()
        #endif
        let own = app.descendants(matching: .any)["live-chat-message-\(FixtureIDs.message(5))"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 30), app.debugDescription)
        let ownActions = app.descendants(matching: .any)["chat-actions-\(FixtureIDs.message(5))"]
        XCTAssertFalse(ownActions.exists, "own message offers Report or Block")
        StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: 60, name: "chat-own-message"))
        let other = app.descendants(matching: .any)["chat-actions-\(FixtureIDs.message(2))"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 10), app.debugDescription)
        #if os(macOS)
            other.click()
        #elseif os(iOS)
            other.tap()
        #endif
        let block = app.descendants(matching: .any)["block-chat-user-\(FixtureIDs.message(2))"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 10), app.debugDescription)
        // The Mac's menu opens past the window's edge: the whole screen, so the frame shows all of it
        StoreScreenshot.capture(
            app, test, .init(language: language, theme: theme, index: 61, name: "chat-other-menu"), wholeScreen: true)
        app.terminate()
    }
}
