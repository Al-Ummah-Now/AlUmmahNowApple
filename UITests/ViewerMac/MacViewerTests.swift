import XCTest

final class MacViewerTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AUNUseFixtures", "YES", "-AUNLanguage", language, "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        return app
    }

    private let card = "video-card-trending-fixture-6"

    /// The menu bar names the app as people know it ("Ummah Now QA", the Debug build's QA name), never the target
    /// ("ViewerMac"): Xcode's generated Info.plist forced CFBundleName to the target name (scripts/check_app_names.py).
    @MainActor
    func testAppMenuIsNamedForTheApp() {
        let app = launch("en")
        let appMenu = app.menuBars.menuBarItems["Ummah Now QA"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 30), app.menuBars.firstMatch.debugDescription)
        XCTAssertFalse(app.menuBars.menuBarItems["ViewerMac"].exists, "the app menu is named for the target")
    }

    @MainActor
    func testEnglishHome() {
        let app = launch("en")
        XCTAssertTrue(app.buttons[card].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Trending"].exists)
    }

    @MainActor
    func testArabicHomeIsMirrored() {
        let app = launch("ar")
        let element = app.buttons[card]
        XCTAssertTrue(element.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["الأكثر رواجًا"].exists)
        XCTAssertGreaterThan(element.frame.midX, app.windows.firstMatch.frame.midX)
        // The toolbar keeps its items (language, theme, what is blocked), at its trailing end: the left
        let settings = app.descendants(matching: .any)["settings-menu"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertLessThan(settings.frame.midX, app.windows.firstMatch.frame.midX)
    }

    /// A notification in the list opens the post it is about, in its own window.
    @MainActor
    func testANotificationOpensItsPost() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", "en", "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureSignedIn", "YES",
            "-AUNFixtureNotifications", "YES",
        ]
        app.launch()
        let bell = app.buttons["notifications-bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 30), app.debugDescription)
        bell.click()
        let row = app.descendants(matching: .any)["notification-fixture-newPost"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription)
        row.click()
        XCTAssertTrue(
            app.descendants(matching: .any)["post-post-2"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
    }

    /// A tap on a system notification: with the window open, and with every window closed.
    @MainActor
    func testASystemNotificationOpensItsPost() {
        for (language, argument) in [
            ("en", "-AUNOpenNotification"), ("ar", "-AUNOpenNotification"), ("en", "-AUNOpenNotificationOnceClosed"),
        ] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-ApplePersistenceIgnoreState", "YES",
                "-AUNFixtureSignedIn", "YES", argument, "/post/post-2",
            ]
            app.launch()
            if argument.hasSuffix("OnceClosed") {
                XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
                app.typeKey("w", modifierFlags: .command)
            }
            XCTAssertTrue(
                app.descendants(matching: .any)["post-post-2"].firstMatch.waitForExistence(timeout: 30),
                "\(language) \(argument): \(app.debugDescription)")
            app.terminate()
        }
    }

    /// A Short that is gone says so in the video's place; Next and the arrow keys go on, also past blocked channels.
    @MainActor
    func testNextGoesOnFromAShortThatIsGoneAndPastBlockedChannels() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", "en", "-ApplePersistenceIgnoreState", "YES", "-AUNFixturePlayable", "YES",
        ]
        let given = app.launchArguments
        app.launchArguments = given + ["-AUNFixtureShorts", "12", "-AUNOpenShort", "gone"]
        app.launch()
        let text = app.staticTexts["This Short did not load. It may have been removed, or the connection was lost."].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.buttons["Try again"].firstMatch.exists)
        let next = app.buttons["viewer-short-next"].firstMatch
        XCTAssertTrue(next.isEnabled)
        next.click()
        let title = app.descendants(matching: .any)["viewer-short-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertFalse(text.exists)
        app.terminate()

        app.launchArguments = given + ["-AUNFixtureShorts", "blocked", "-AUNOpenShort", "fixture-4"]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 30), app.debugDescription)
        app.typeKey(.downArrow, modifierFlags: [])
        let note = app.staticTexts["Nothing new yet. Press Next to keep looking."].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
        next.click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 15))
        XCTAssertTrue(title.waitForExistence(timeout: 15))
    }

    /// With Comments open the arrow keys do not move on behind it, which would close it with what is written there.
    @MainActor
    func testArrowKeysLeaveAnOpenSheetAlone() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", "en", "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureShorts", "12",
            "-AUNOpenShort", "fixture-4",
        ]
        app.launch()
        let comments = app.buttons["viewer-short-comments"].firstMatch
        XCTAssertTrue(comments.waitForExistence(timeout: 30), app.debugDescription)
        comments.click()
        let description = app.descendants(matching: .any)["short-description"].firstMatch
        XCTAssertTrue(description.waitForExistence(timeout: 15), app.debugDescription)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertFalse(description.waitForNonExistence(timeout: 4), "Comments closed")
    }

    /// Space and the arrows belong to the comment being written, not to the player behind it: on a video's page and on a Short.
    @MainActor
    func testACommentKeepsItsSpaces() {
        for (video, comments) in [("fixture-1", "watch-comments"), ("fixture-4", "viewer-short-comments")] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNLanguage", "en", "-ApplePersistenceIgnoreState", "YES",
                "-AUNFixtureSignedIn", "YES", "-AUNOpenVideo", video,
            ]
            app.launch()
            let open = app.buttons[comments].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 30), app.debugDescription)
            open.click()
            let field = app.descendants(matching: .any)["comment-field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
            field.click()
            field.typeText("A useful lesson")
            let holds = { (text: String) in
                self.wait(
                    for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)],
                    timeout: 10)
            }
            holds("A useful lesson")
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeText("s ")
            holds("A useful lessos n")
            app.terminate()
        }
    }

    @MainActor
    func testVideoOpensInItsOwnWindow() {
        let app = launch("en")
        let element = app.buttons[card]
        XCTAssertTrue(element.waitForExistence(timeout: 30))
        // The card can sit below the fold of a small CI screen; the hero's Watch now opens the same window.
        // On the Mac the hero's container identifier covers its children, so find the button by its label.
        let watch = app.buttons["Watch now"].firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 10))
        let windows = app.windows.count
        watch.click()
        let title = app.staticTexts["watch-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertGreaterThan(app.windows.count, windows)
    }

    /// A report's note is in sight above the buttons, and a question ends after its buttons.
    @MainActor
    func testASheetIsAsTallAsItsPage() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", "en", "-ApplePersistenceIgnoreState", "YES",
            "-AUNFixtureSignedIn", "YES", "-AUNOpenVideo", "fixture-1", "-AUNWatchWindowHeight", "840",
        ]
        app.launch()
        let part = { (id: String) in app.descendants(matching: .any).matching(identifier: id).firstMatch }
        let press = { (id: String) in
            XCTAssertTrue(part(id).waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
            part(id).click()
        }
        for id in ["watch-comments", "comment-menu-c-2", "comment-report-c-2"] { press(id) }
        XCTAssertTrue(part("report-send").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(part("report-details").isHittable, app.debugDescription)
        XCTAssertLessThan(part("report-details").frame.maxY, part("report-send").frame.minY)
        XCTAssertEqual(part("report-send").frame.height, part("report-done").frame.height, accuracy: 1)
        for id in ["report-done", "comment-menu-c-2", "comment-block-c-2"] { press(id) }
        let block = part("block-confirm-action")
        XCTAssertTrue(block.waitForExistence(timeout: 10), app.debugDescription)
        let sheets = app.sheets.containing(.button, identifier: "block-confirm-action").allElementsBoundByIndex
        let end = sheets.map(\.frame).min { $0.height < $1.height }?.maxY ?? .infinity
        XCTAssertLessThan(end - block.frame.maxY, 48, app.debugDescription)
    }
}
