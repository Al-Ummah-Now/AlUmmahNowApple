import XCTest

/// Review frames of the website's rule on own content: signed in as the fixture viewer (Maryam Siddiqui), her own
/// live-chat message's menu offers Remove (never Report or Block), and someone else's opens with Report and Block.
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
        #if os(iOS)
            // The page to its end, so the chat's last message (hers) clears the tab bar
            app.descendants(matching: .any)["live-title"].firstMatch.swipeUp()
        #endif
        // Her own message: Remove only, never Report or Block
        let ownActions = app.descendants(matching: .any)["chat-actions-\(FixtureIDs.message(5))"].firstMatch
        XCTAssertTrue(ownActions.waitForExistence(timeout: 10), app.debugDescription)
        #if os(macOS)
            ownActions.click()
        #elseif os(iOS)
            ownActions.tap()
        #endif
        let remove = app.descendants(matching: .any)["remove-own-chat-\(FixtureIDs.message(5))"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(
            app.descendants(matching: .any)["block-chat-user-\(FixtureIDs.message(5))"].exists, "own message offers Block")
        StoreScreenshot.capture(
            app, test, .init(language: language, theme: theme, index: 60, name: "chat-own-message"), wholeScreen: true)
        // The menu closes without choosing
        #if os(macOS)
            app.typeKey(.escape, modifierFlags: [])
        #elseif os(iOS)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        #endif
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10), app.debugDescription)
        // Someone else's message whose name is in view: Khadija Haddad on the Mac, Bilal Ahmed under the iPhone's pin
        #if os(macOS)
            let otherIndex = 2
        #else
            let otherIndex = 4
        #endif
        let other = app.descendants(matching: .any)["chat-actions-\(FixtureIDs.message(otherIndex))"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 10), app.debugDescription)
        #if os(macOS)
            other.click()
        #elseif os(iOS)
            other.tap()
        #endif
        let block = app.descendants(matching: .any)["block-chat-user-\(FixtureIDs.message(otherIndex))"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 10), app.debugDescription)
        // The Mac's menu opens past the window's edge: the whole screen, so the frame shows all of it
        StoreScreenshot.capture(
            app, test, .init(language: language, theme: theme, index: 61, name: "chat-other-menu"), wholeScreen: true)
        app.terminate()
    }
}
