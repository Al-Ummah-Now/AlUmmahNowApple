import XCTest

/// Pictures of Subscriptions and All subscriptions in every state, from the app itself on fixture channels. Dark has them
/// all; light has the page and both layouts.
@MainActor
enum ViewerSubscriptionFrames {
    private struct Scene {
        let index: Int
        let name: String
        var arguments: [String] = []
        /// Opens All subscriptions in this layout.
        var layout: String?
        /// What is there once the page has what it will show.
        let ready: String
        var inLight = false
    }

    private static func state(_ name: String) -> [String] { ["-AUNFixtureSubscriptions", name] }
    private static func count(_ number: Int) -> [String] { ["-AUNFixtureSubscriptionCount", String(number)] }

    private static let scenes: [Scene] = [
        .init(index: 1, name: "row", ready: "subscribed-channel-fixture-channel", inLight: true),
        .init(index: 3, name: "row-one", arguments: count(1), ready: "subscribed-channel-fixture-channel"),
        .init(index: 4, name: "row-loading", arguments: state("loading"), ready: "subscribed-channels-heading"),
        .init(index: 5, name: "row-failed", arguments: state("failed"), ready: "subscribed-channels-retry"),
        .init(index: 6, name: "row-failed-no-videos", arguments: state("failedEmpty"), ready: "subscriptions-feed-noVideos"),
        .init(index: 7, name: "row-no-videos", arguments: state("noVideos"), ready: "subscriptions-feed-noVideosYet"),
        .init(index: 8, name: "row-none-shown", arguments: state("hidden"), ready: "subscribed-channels-all"),
        .init(index: 9, name: "not-subscribed", arguments: state("none"), ready: "subscriptions-feed-notSubscribed"),
        .init(index: 20, name: "all-grid-1", arguments: count(1), layout: "grid", ready: "subscription-fixture-channel"),
        .init(index: 21, name: "all-list-1", arguments: count(1), layout: "list", ready: "subscription-fixture-channel"),
        .init(index: 22, name: "all-grid-7", arguments: count(7), layout: "grid", ready: "subscription-fixture-channel"),
        .init(index: 23, name: "all-list-7", arguments: count(7), layout: "list", ready: "subscription-fixture-channel"),
        .init(
            index: 24, name: "all-grid-40", arguments: count(40), layout: "grid", ready: "subscription-fixture-channel",
            inLight: true),
        .init(
            index: 26, name: "all-list-40", arguments: count(40), layout: "list", ready: "subscription-fixture-channel",
            inLight: true),
        .init(index: 28, name: "all-loading-grid", arguments: state("loading"), layout: "grid", ready: "subscriptions-loading"),
        .init(index: 29, name: "all-loading-list", arguments: state("loading"), layout: "list", ready: "subscriptions-loading"),
        .init(index: 30, name: "all-failed", arguments: state("failed"), layout: "grid", ready: "subscriptions-failed"),
    ]

    static func record(_ test: XCTestCase, language: String, theme: String) {
        for scene in scenes where theme == "dark" || scene.inLight {
            let app = open(language, theme, arguments: scene.arguments, layout: scene.layout)
            func shot(_ index: Int, _ name: String) {
                StoreScreenshot.capture(
                    app, test, .init(language: language, theme: theme, index: index, name: name), checksEdges: false)
            }
            let ready = app.descendants(matching: .any)[scene.ready].firstMatch
            XCTAssertTrue(ready.waitForExistence(timeout: 30), "\(scene.name): \(app.debugDescription)")
            shot(scene.index, scene.name)
            if theme == "dark" {
                switch scene.index {
                case 1:
                    toRowEnd(app)
                    shot(2, "row-end")
                case 24:
                    scroll(app)
                    shot(25, "all-grid-40-lower")
                case 23:
                    unsubscribeAndUndo(app, shot)
                default: break
                }
            }
            app.terminate()
        }
        if theme == "dark" { search(test, language) }
    }

    /// Subscriptions, or All subscriptions from the row's heading.
    static func open(_ language: String, _ theme: String, arguments: [String], layout: String?) -> XCUIApplication {
        var extra = ["-AUNReviewDestination", "more", "-AUNFixtureSignedIn", "YES"] + arguments
        if let layout { extra += ["-viewer.subscriptions.view", layout] }
        #if os(macOS)
            extra += ["-AUNWindowHeight", "850"]
        #endif
        let app = StoreScreenshot.launch(language, theme, extra: extra)
        #if os(iOS)
            let entry = app.buttons["viewer-subscriptions"].firstMatch
        #else
            let entry = app.descendants(matching: .any)["viewer-subscriptions"].firstMatch
        #endif
        ViewerNavigationFrames.open(entry, in: app)
        guard layout != nil else { return app }
        #if os(tvOS)
            pause(3)
        #endif
        ViewerNavigationFrames.open(app.buttons["subscribed-channels-heading"].firstMatch, in: app)
        #if os(tvOS)
            pause(3)
        #endif
        return app
    }

    /// Every channel is reachable: the row reads on until its last item.
    static func toRowEnd(_ app: XCUIApplication) {
        let last = app.buttons["subscribed-channels-all"].firstMatch
        #if os(tvOS)
            _ = moveOntoRow(app)
            for _ in 0..<24 where !(last.exists && last.hasFocus) { XCUIRemote.shared.press(app.isArabic ? .left : .right) }
            XCTAssertTrue(last.hasFocus, app.debugDescription)
        #elseif os(macOS)
            let next = app.buttons["subscribed-channels-next"].firstMatch
            for _ in 0..<8 where next.exists {
                next.click()
                pause(1.2)
            }
            XCTAssertTrue(last.isHittable, app.debugDescription)
        #else
            let window = app.windows.firstMatch.frame
            let first = app.buttons["subscribed-channel-fixture-channel"].firstMatch
            let height = (first.frame.midY - window.minY) / window.height
            let (from, to) = app.isArabic ? (0.15, 0.85) : (0.85, 0.15)
            for _ in 0..<10 where !(last.exists && window.insetBy(dx: 10, dy: 0).contains(last.frame)) {
                app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: height))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: height)))
                pause(0.8)
            }
            XCTAssertTrue(last.isHittable, app.debugDescription)
        #endif
    }

    #if os(tvOS)
        /// Down or up to the row of channels.
        static func moveOntoRow(_ app: XCUIApplication) -> Bool {
            let first = app.buttons["subscribed-channel-fixture-channel"].firstMatch
            for _ in 0..<8 where !first.hasFocus {
                let heading = app.buttons["subscribed-channels-heading"].firstMatch
                XCUIRemote.shared.press(heading.hasFocus ? .down : .up)
            }
            return first.hasFocus
        }
    #endif

    private static func scroll(_ app: XCUIApplication) {
        #if os(tvOS)
            for _ in 0..<5 { XCUIRemote.shared.press(.down) }
        #elseif os(macOS)
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).scroll(byDeltaX: 0, deltaY: -700)
        #else
            app.swipeUp()
        #endif
    }

    /// The question, the offer to undo, and the channel back in its place.
    private static func unsubscribeAndUndo(_ app: XCUIApplication, _ shot: (Int, String) -> Void) {
        let row = app.descendants(matching: .any)["subscription-patience-daily"].firstMatch
        press(app.buttons["unsubscribe-patience-daily"].firstMatch, in: app)
        let confirm = confirmation(app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        shot(31, "unsubscribe-question")
        press(confirm, in: app)
        let undo = app.buttons["subscriptions-undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        // The picture waits for the page to be still, and the offer stays for ten seconds.
        shot(32, "unsubscribed-undo")
        #if os(macOS)
            // The offer lies over the page and moves nothing.
            XCTAssertTrue(undo.isHittable, app.debugDescription)
            XCTAssertTrue(app.descendants(matching: .any)["subscriptions-count"].firstMatch.isHittable, app.debugDescription)
        #endif
    }

    static func confirmation(_ app: XCUIApplication) -> XCUIElement {
        let words = app.isArabic ? "إلغاء الاشتراك" : "Unsubscribe"
        #if os(macOS)
            return app.sheets.buttons[words].firstMatch
        #elseif os(iOS)
            return app.alerts.buttons[words].firstMatch
        #else
            return app.buttons[words].firstMatch
        #endif
    }

    static func press(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), app.debugDescription)
        #if os(tvOS)
            for _ in 0..<30 where !element.hasFocus {
                let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                guard focused.exists else {
                    XCUIRemote.shared.press(.down)
                    continue
                }
                let (from, to) = (focused.frame, element.frame)
                if to.midY > from.maxY {
                    XCUIRemote.shared.press(.down)
                } else if to.midY < from.minY {
                    XCUIRemote.shared.press(.up)
                } else {
                    XCUIRemote.shared.press(to.midX > from.midX ? .right : .left)
                }
            }
            XCTAssertTrue(element.hasFocus, app.debugDescription)
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            element.click()
        #else
            element.tap()
        #endif
    }

    /// A search with an answer and one without.
    private static func search(_ test: XCTestCase, _ language: String) {
        #if !os(tvOS)
            let app = open(language, "dark", arguments: count(40), layout: "grid")
            let field = app.textFields["subscriptions-search"].firstMatch
            press(field, in: app)
            field.typeText(language == "ar" ? "الصبر" : "Garden")
            let gone = app.descendants(matching: .any)["subscription-evening-circle"].firstMatch
            XCTAssertTrue(gone.waitForNonExistence(timeout: 15), app.debugDescription)
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: "dark", index: 33, name: "all-search"), checksEdges: false)
            field.typeText("zzz")
            XCTAssertTrue(
                app.descendants(matching: .any)["subscriptions-none-match"].firstMatch.waitForExistence(timeout: 15),
                app.debugDescription)
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: "dark", index: 34, name: "all-nothing-found"), checksEdges: false)
            app.terminate()
        #endif
    }

    static func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}

extension XCUIApplication {
    fileprivate var isArabic: Bool { launchArguments.contains("(ar)") }
}
