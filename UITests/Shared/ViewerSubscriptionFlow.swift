import XCTest

/// The viewer's way through their subscriptions, by touch, pointer or remote: the row to its end, a channel's page and its
/// new mark, All subscriptions in both layouts, and an unsubscribe with Undo.
@MainActor
enum ViewerSubscriptionFlow {
    static func run(_ language: String) {
        let arabic = language == "ar"
        let app = ViewerSubscriptionFrames.open(language, "dark", arguments: [], layout: nil)
        let new = app.buttons["subscribed-channel-patience-daily"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(spoken(new), arabic ? "الصبر كل يوم، مرئيات جديدة" : "Patience Every Day, new videos")
        XCTAssertEqual(
            spoken(app.buttons["subscribed-channel-evening-circle"].firstMatch),
            arabic ? "حلقة المساء، مباشر الآن" : "Evening Circle, live now")

        // The channel's page, and back: its videos are no longer new
        ViewerSubscriptionFrames.press(new, in: app)
        XCTAssertTrue(app.buttons["viewer-channel-tab-about"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        back(app)
        XCTAssertTrue(eventually { new.exists && spoken(new) == (arabic ? "الصبر كل يوم" : "Patience Every Day") }, new.label)
        #if os(tvOS)
            XCTAssertTrue(eventually { new.hasFocus }, "Back lost the channel's place")
        #endif

        // The end of the row opens All subscriptions
        ViewerSubscriptionFrames.toRowEnd(app)
        ViewerSubscriptionFrames.press(app.buttons["subscribed-channels-all"].firstMatch, in: app)
        let grid = app.buttons["subscriptions-view-grid"].firstMatch
        let list = app.buttons["subscriptions-view-list"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(list.label, arabic ? "قائمة" : "List")
        ViewerSubscriptionFrames.press(list, in: app)
        XCTAssertTrue(eventually { list.isSelected && !grid.isSelected })
        ViewerSubscriptionFrames.press(grid, in: app)
        XCTAssertTrue(eventually { grid.isSelected && !list.isSelected })

        // Unsubscribe asks, and can be undone
        let channel = app.buttons["subscription-open-evening-circle"].firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        ViewerSubscriptionFrames.press(app.buttons["unsubscribe-evening-circle"].firstMatch, in: app)
        ViewerSubscriptionFrames.press(ViewerSubscriptionFrames.confirmation(app), in: app)
        XCTAssertTrue(channel.waitForNonExistence(timeout: 10), app.debugDescription)
        ViewerSubscriptionFrames.press(app.buttons["subscriptions-undo"].firstMatch, in: app)
        XCTAssertTrue(channel.waitForExistence(timeout: 10), app.debugDescription)

        // Without it, the channel has left the row too when the page is back
        ViewerSubscriptionFrames.press(app.buttons["unsubscribe-evening-circle"].firstMatch, in: app)
        ViewerSubscriptionFrames.press(ViewerSubscriptionFrames.confirmation(app), in: app)
        XCTAssertTrue(channel.waitForNonExistence(timeout: 10))
        back(app)
        let heading = app.buttons["subscribed-channels-heading"].firstMatch
        let left = arabic ? "١٣ قناة" : "13 channels"
        XCTAssertTrue(eventually { heading.exists && spoken(heading).contains(left) }, heading.label)
        app.terminate()
    }

    /// A name in a sentence stands between marks that keep its direction (U+2068 … U+2069).
    private static func spoken(_ element: XCUIElement) -> String {
        element.label.filter { !"\u{2068}\u{2069}".contains($0) }
    }

    private static func back(_ app: XCUIApplication) {
        #if os(tvOS)
            XCUIRemote.shared.press(.menu)
        #elseif os(macOS)
            let named = NSPredicate(format: "identifier CONTAINS[c] 'back' OR label IN {'Back', 'رجوع', 'الخلف'}")
            let button = app.toolbars.buttons.matching(named).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
            button.click()
        #else
            let button = app.navigationBars.buttons["BackButton"].firstMatch
            (button.exists ? button : app.navigationBars.buttons.element(boundBy: 0)).tap()
        #endif
    }

    private static func eventually(_ timeout: TimeInterval = 12, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            ViewerSubscriptionFrames.pause(0.25)
        }
        return condition()
    }
}
