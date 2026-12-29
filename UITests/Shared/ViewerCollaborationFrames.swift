import XCTest

/// Pictures of the channels credited on a video, from the app itself on fixtures: cards, the watch page, the list with
/// one Subscribe per channel, Shorts, comments, the channel page and the notice. The last one has the feature off.
@MainActor
enum ViewerCollaborationFrames {
    private static let on = ["-AUNFixtureCollaborations", "YES", "-AUNFixtureSignedIn", "YES"]
    private static let three = "fixture-1"
    private static let two = "fixture-2"

    private struct Frames {
        let test: XCTestCase
        let language: String
        let theme: String

        @MainActor
        func launch(_ extra: [String]) -> XCUIApplication { StoreScreenshot.launch(language, theme, extra: extra) }

        @MainActor
        func shoot(_ app: XCUIApplication, _ index: Int, _ name: String) {
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: index, name: "collab-\(name)"), checksEdges: false)
        }
    }

    static func record(_ test: XCTestCase, language: String, theme: String) {
        let frames = Frames(test: test, language: language, theme: theme)
        watch(frames)
        // Light has the watch page and its list; dark has every page.
        guard theme == "dark" else { return }
        twoChannels(frames)
        forKids(frames)
        cards(frames)
        shorts(frames)
        channel(frames)
        #if !os(tvOS)
            comments(frames)
            notices(frames)
        #endif
        switchedOff(frames)
    }

    private static func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private static func waitFor(_ app: XCUIApplication, _ identifier: String) {
        XCTAssertTrue(element(app, identifier).waitForExistence(timeout: 30), "\(identifier)\n\(app.debugDescription)")
    }

    /// The names on a card. The Mac reads a card as one button, so there they are part of the card's own label.
    private static func cardCredit(_ app: XCUIApplication, _ language: String) -> XCUIElement {
        #if os(macOS)
            let more = language == "ar" ? "أخر" : " more"
            return app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH 'video-card-' AND label CONTAINS %@", more)
            ).firstMatch
        #else
            return element(app, "card-credit")
        #endif
    }

    private static func openWatch(_ frames: Frames, _ id: String, _ extra: [String] = on) -> XCUIApplication {
        frames.launch(["-AUNOpenVideo", id, "-AUNWatchWindowHeight", "800"] + extra)
    }

    private static func openList(_ app: XCUIApplication, paused: Bool = false) {
        #if os(tvOS)
            openFromPlayer(app, paused: paused)
        #else
            reveal(app, "watch-credit-open")
            press(app, "watch-credit-open")
        #endif
        waitFor(app, "credited-sheet")
        waitFor(app, "credited-channel-fixture-study-circle")
    }

    // MARK: Pages

    /// Three collaborators: the page, the list, one more subscription, then all of them.
    private static func watch(_ frames: Frames) {
        let app = openWatch(frames, three)
        #if os(tvOS)
            showBar(app, forPicture: true)
            frames.shoot(app, 1, "watch")
        #else
            reveal(app, "watch-credit-open")
            waitFor(app, "watch-credit-subscribe")
            frames.shoot(app, 1, "watch")
        #endif
        openList(app, paused: true)
        waitFor(app, "credited-subscribe-fixture-hadith-families")
        frames.shoot(app, 2, "list")
        guard frames.theme == "dark" else { return app.terminate() }
        for id in ["fixture-hadith-families", "fixture-classical-centre", "fixture-channel"] {
            let button = app.buttons["credited-subscribe-\(id)"].firstMatch
            guard button.waitForExistence(timeout: 15) else { continue }
            press(app, "credited-subscribe-\(id)")
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 15), .completed, "\(id)\n\(app.debugDescription)")
        }
        frames.shoot(app, 3, "list-all")
        #if !os(tvOS)
            press(app, "credited-done")
            XCTAssertTrue(element(app, "credited-sheet").waitForNonExistence(timeout: 10))
            frames.shoot(app, 4, "watch-all")
        #endif
        app.terminate()
    }

    private static func twoChannels(_ frames: Frames) {
        let app = openWatch(frames, two)
        #if os(tvOS)
            showBar(app, forPicture: true)
        #else
            reveal(app, "watch-credit-open")
        #endif
        frames.shoot(app, 5, "watch-two")
        app.terminate()
    }

    /// Names and pictures only: nothing to subscribe to.
    private static func forKids(_ frames: Frames) {
        let app = openWatch(frames, three, ["-AUNFixtureCollaborations", "kids", "-AUNFixtureSignedIn", "YES"])
        openList(app)
        let subscribe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'credited-subscribe-'"))
        XCTAssertEqual(subscribe.count, 0)
        frames.shoot(app, 6, "kids")
        app.terminate()
    }

    private static func cards(_ frames: Frames) {
        let app = frames.launch(on + ["-AUNReviewDestination", "search", "-AUNReviewQuery", "a", "-AUNWindowHeight", "850"])
        XCTAssertTrue(cardCredit(app, frames.language).waitForExistence(timeout: 30), app.debugDescription)
        frames.shoot(app, 7, "cards")
        app.terminate()
        let home = frames.launch(on + ["-AUNWindowHeight", "882"])
        #if os(tvOS)
            XCTAssertTrue(home.buttons["hero"].waitForExistence(timeout: 30))
            for _ in 0..<2 { XCUIRemote.shared.press(.down) }
        #else
            waitFor(home, "home-hero")
            for _ in 0..<3 where !cardCredit(home, frames.language).isHittable { scroll(home) }
        #endif
        frames.shoot(home, 8, "home")
        home.terminate()
    }

    private static func shorts(_ frames: Frames) {
        let app = frames.launch(on + ["-AUNReviewDestination", "more", "-AUNWindowHeight", "850"])
        let row = app.buttons[frames.language == "ar" ? "المقاطع القصيرة" : "Shorts"].firstMatch
        ViewerNavigationFrames.open(row, in: app)
        waitFor(app, "viewer-short-player")
        waitFor(app, "watch-credit-open")
        frames.shoot(app, 9, "short")
        app.terminate()
    }

    private static func channel(_ frames: Frames) {
        let app = frames.launch(on + ["-AUNOpenChannel", "fixture-channel", "-AUNWindowHeight", "850"])
        for _ in 0..<12 where !(element(app, "channel-collaborations").exists && isShown(app, "channel-collaborations")) {
            scroll(app)
        }
        waitFor(app, "channel-collaborations")
        frames.shoot(app, 10, "channel")
        app.terminate()
    }

    #if !os(tvOS)
        private static func comments(_ frames: Frames) {
            let app = openWatch(frames, three)
            reveal(app, "watch-comments")
            press(app, "watch-comments")
            waitFor(app, "comment-role-creator")
            waitFor(app, "comment-role-collaborator")
            frames.shoot(app, 11, "comments")
            app.terminate()
        }

        private static func notices(_ frames: Frames) {
            let app = frames.launch(on + ["-AUNFixtureNotifications", "YES"])
            press(app, "notifications-bell")
            waitFor(app, "notification-fixture-collaboration")
            frames.shoot(app, 12, "notice")
            let toggle = "notifications-collaborations-toggle"
            // From a point on the iPad's sheet, which ends above the page's own; once more brings its explanation too
            for _ in 0..<8 where !(isShown(app, toggle) && element(app, toggle).isHittable) { scroll(app, from: 0.6) }
            scroll(app, from: 0.6)
            waitFor(app, "notifications-collaborations-toggle")
            frames.shoot(app, 13, "notice-setting")
            app.terminate()
        }
    #endif

    /// The page as it always was: one channel with its own row, and nothing of the feature.
    private static func switchedOff(_ frames: Frames) {
        let app = openWatch(frames, three, ["-AUNFixtureSignedIn", "YES"])
        #if os(tvOS)
            showBar(app, forPicture: true)
        #else
            waitFor(app, "watch-channel-link")
            reveal(app, "watch-channel-link")
        #endif
        for identifier in ["watch-credit", "watch-credit-open"] {
            XCTAssertFalse(element(app, identifier).exists, identifier)
        }
        XCTAssertFalse(cardCredit(app, frames.language).exists)
        frames.shoot(app, 14, "off")
        app.terminate()
    }

    // MARK: Moving about

    private static func isShown(_ app: XCUIApplication, _ identifier: String) -> Bool {
        let target = element(app, identifier)
        guard target.exists else { return false }
        let window = app.windows.firstMatch.frame
        return target.frame.minY >= window.minY && target.frame.minY < window.maxY - 260
    }

    private static func reveal(_ app: XCUIApplication, _ identifier: String) {
        waitFor(app, identifier)
        for _ in 0..<8 where !element(app, identifier).isHittable { scroll(app) }
        XCTAssertTrue(element(app, identifier).isHittable, "\(identifier)\n\(app.debugDescription)")
    }

    private static func press(_ app: XCUIApplication, _ identifier: String) {
        waitFor(app, identifier)
        #if os(tvOS)
            let target = app.buttons[identifier].firstMatch
            for _ in 0..<6 where !target.hasFocus { XCUIRemote.shared.press(.down) }
            for _ in 0..<8 where !target.hasFocus { XCUIRemote.shared.press(.up) }
            XCTAssertTrue(target.hasFocus, "\(identifier)\n\(app.debugDescription)")
            XCUIRemote.shared.press(.select)
        #elseif os(macOS)
            element(app, identifier).click()
        #else
            element(app, identifier).tap()
        #endif
    }

    private static func scroll(_ app: XCUIApplication, from height: CGFloat = 0.8) {
        #if os(tvOS)
            XCUIRemote.shared.press(.down)
        #elseif os(macOS)
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7))
                .scroll(byDeltaX: 0, deltaY: -260)
        #else
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: height))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -260)), withVelocity: .slow,
                thenHoldForDuration: 0.2)
        #endif
    }

    #if os(tvOS)
        /// The player's own bar, with the names under the title and the credit's button.
        /// It fades while the video plays: paused, it stays for its picture.
        private static func showBar(_ app: XCUIApplication, forPicture: Bool = false) {
            XCTAssertTrue(app.otherElements["player"].waitForExistence(timeout: 30), app.debugDescription)
            let report = app.cells["tv-report-video"]
            for _ in 0..<3 where !report.exists { XCUIRemote.shared.press(.up) }
            XCTAssertTrue(report.waitForExistence(timeout: 20), app.debugDescription)
            if forPicture { XCUIRemote.shared.press(.playPause) }
        }

        /// A playing video puts its bar away while a slow machine still moves the focus: the video is paused first.
        private static func openFromPlayer(_ app: XCUIApplication, paused: Bool) {
            let credit = app.cells["watch-credit-open"]
            for round in 0..<3 {
                showBar(app, forPicture: !paused && round == 0)
                XCTAssertTrue(credit.waitForExistence(timeout: 20), app.debugDescription)
                for _ in 0..<2 where !(credit.exists && credit.hasFocus) { XCUIRemote.shared.press(.up) }
                for _ in 0..<6 where !(credit.exists && credit.hasFocus) { XCUIRemote.shared.press(.left) }
                for _ in 0..<8 where !(credit.exists && credit.hasFocus) { XCUIRemote.shared.press(.right) }
                if credit.exists, credit.hasFocus { return XCUIRemote.shared.press(.select) }
            }
            XCTFail("watch-credit-open has no focus\n\(app.debugDescription)")
        }
    #endif
}
