import XCTest

/// The signed-in viewer's actions on fixtures (no network): like, subscribe and the bell, Save to Watch later and a new
/// playlist, the in-app report, and the library (history cleared, a playlist deleted), in English and in Arabic.
final class ViewerActionsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, signedIn: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNOpenVideo", "fixture-1",
        ]
        if signedIn { app.launchArguments += ["-AUNFixtureSignedIn", "YES"] }
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Scrolls the watch page until the element is on screen.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !(element.exists && element.isHittable) && tries < 6 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
    }

    /// Polls until the condition holds (SwiftUI updates a control's value a moment after the tap).
    @MainActor
    private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        // The system back button, by its identifier: on iPad the bar also holds Show Sidebar, which can come first.
        let backButton = app.navigationBars.buttons["BackButton"]
        (backButton.exists ? backButton : app.navigationBars.buttons.element(boundBy: 0)).tap()
    }

    /// The library is "You" in More: the tab bar on iPhone, the sidebar on iPad (opened first when it is hidden).
    @MainActor
    private func openLibrary(_ app: XCUIApplication, language: String) {
        let tab = app.tabBars.buttons[language == "ar" ? "المزيد" : "More"]
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
        } else {
            // iPad in portrait hides the split view's sidebar behind the system Show Sidebar button (its label stays
            // English: it follows the simulator's language, not the app's).
            let section = element(app, "section-more")
            let sidebar = app.navigationBars.buttons["Show Sidebar"]
            if !section.exists, sidebar.exists { sidebar.tap() }
            XCTAssertTrue(section.waitForExistence(timeout: 10))
            section.tap()
        }
        let library = element(app, "more-library")
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
    }

    @MainActor
    func testLikeSubscribeSaveReportAndTheLibrary() throws {
        let app = launch("en", signedIn: true)
        let like = element(app, "watch-like")
        XCTAssertTrue(like.waitForExistence(timeout: 30))
        reveal(like, in: app)

        // Like: the count goes up at once and the button is selected.
        XCTAssertTrue(eventually { Int(like.value as? String ?? "") ?? 0 > 0 })
        let before = try XCTUnwrap(Int(like.value as? String ?? ""))
        like.tap()
        XCTAssertTrue(eventually(10) { like.isSelected })
        XCTAssertTrue(eventually { Int(like.value as? String ?? "") == before + 1 })

        // Subscribe, then the bell: All.
        let subscribe = app.buttons["watch-subscribe"]
        XCTAssertEqual(subscribe.label, "Subscribe")
        subscribe.tap()
        XCTAssertTrue(eventually(10) { subscribe.label == "Subscribed" })
        let bell = element(app, "watch-bell")
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        bell.tap()
        element(app, "watch-bell-all").tap()
        XCTAssertTrue(eventually { bell.value as? String == "All" })
        bell.tap()
        element(app, "watch-bell-none").tap()
        XCTAssertTrue(eventually { bell.value as? String == "None" })

        // Save: Watch later, and a new playlist the video goes into.
        app.buttons["watch-save"].tap()
        let watchLater = element(app, "save-watch-later")
        XCTAssertTrue(watchLater.waitForExistence(timeout: 10))
        XCTAssertFalse(watchLater.isSelected)
        watchLater.tap()
        XCTAssertTrue(eventually(10) { watchLater.isSelected })
        element(app, "save-new-playlist").tap()
        let title = app.textFields["save-new-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        title.typeText("Ramadan nights")
        app.buttons["save-create"].tap()
        let created = element(app, "save-playlist-fixture-playlist-new-1")
        XCTAssertTrue(created.waitForExistence(timeout: 10))
        XCTAssertTrue(created.isSelected)
        app.buttons["save-done"].tap()

        // Report the video in the app.
        element(app, "watch-actions-menu").tap()
        app.buttons["report-video"].tap()
        let spam = element(app, "report-reason-spam")
        XCTAssertTrue(spam.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["report-send"].isEnabled)
        spam.tap()
        reveal(app.buttons["report-send"], in: app)
        app.buttons["report-send"].tap()
        XCTAssertTrue(element(app, "report-sent").waitForExistence(timeout: 10))
        app.buttons["report-done"].tap()

        checkLibrary(in: app)
    }

    @MainActor
    private func checkLibrary(in app: XCUIApplication) {
        // The library: Watch later holds the video; the new playlist is deleted; history is cleared.
        back(app)
        openLibrary(app, language: "en")
        element(app, "library-watch-later").tap()
        XCTAssertTrue(element(app, "watch-later-fixture-1").waitForExistence(timeout: 10))
        back(app)
        element(app, "library-liked").tap()
        XCTAssertTrue(element(app, "liked-fixture-1").waitForExistence(timeout: 10))
        back(app)
        element(app, "library-playlists").tap()
        let playlist = element(app, "playlist-fixture-playlist-new-1")
        XCTAssertTrue(playlist.waitForExistence(timeout: 10))
        playlist.tap()
        XCTAssertTrue(element(app, "playlist-video-fixture-1").waitForExistence(timeout: 10))
        // Editing: Save ends the page, below the videos, and closes the form.
        element(app, "playlist-actions").tap()
        app.buttons["playlist-edit"].tap()
        let save = app.buttons["playlist-edit-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(save.frame.minY, element(app, "playlist-video-fixture-1").frame.maxY)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        element(app, "playlist-actions").tap()
        app.buttons["playlist-delete"].tap()
        let delete = app.buttons["confirm-action"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["confirm-cancel"].exists)
        delete.tap()
        XCTAssertTrue(element(app, "playlist-fixture-playlist-friday").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "playlist-fixture-playlist-new-1").exists)
        back(app)
        element(app, "library-history").tap()
        let clear = app.buttons["history-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 10))
        clear.tap()
        let confirmClear = app.buttons["confirm-action"].firstMatch
        XCTAssertTrue(confirmClear.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["confirm-cancel"].exists)
        confirmClear.tap()
        XCTAssertTrue(element(app, "history-empty").waitForExistence(timeout: 10))
        back(app)
        element(app, "library-subscriptions").tap()
        XCTAssertTrue(element(app, "subscription-fixture-channel").waitForExistence(timeout: 10))
    }

    @MainActor
    func testArabicGuestSignsInToLikeThenSavesAndReports() {
        let app = launch("ar", signedIn: false)
        let like = element(app, "watch-like")
        XCTAssertTrue(like.waitForExistence(timeout: 30))
        reveal(like, in: app)
        // Right to left: Like starts the buttons on the right, before Save. (On iPad the buttons share the channel's
        // row, after the channel, so they are not on the window's right half.)
        XCTAssertGreaterThan(like.frame.midX, element(app, "watch-save").frame.midX)
        XCTAssertEqual(app.buttons["watch-subscribe"].label, "اشتراك")

        // A guest is asked to sign in, and the like goes on.
        like.tap()
        XCTAssertTrue(eventually(20) { like.isSelected })
        let arabicCount = like.value as? String ?? ""
        XCTAssertFalse(arabicCount.isEmpty)
        XCTAssertTrue(arabicCount.allSatisfy { "٠١٢٣٤٥٦٧٨٩".contains($0) })

        app.buttons["watch-subscribe"].tap()
        XCTAssertTrue(eventually { app.buttons["watch-subscribe"].label == "مشترك" })

        app.buttons["watch-save"].tap()
        let watchLater = element(app, "save-watch-later")
        XCTAssertTrue(watchLater.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["المشاهدة لاحقًا"].exists)
        watchLater.tap()
        XCTAssertTrue(eventually(10) { watchLater.isSelected })
        app.buttons["save-done"].tap()

        element(app, "watch-actions-menu").tap()
        app.buttons["report-video"].tap()
        XCTAssertTrue(app.staticTexts["سلامة الأطفال"].waitForExistence(timeout: 10))
        let misinformation = element(app, "report-reason-misinformation")
        reveal(misinformation, in: app)
        misinformation.tap()
        reveal(app.buttons["report-send"], in: app)
        app.buttons["report-send"].tap()
        XCTAssertTrue(element(app, "report-sent").waitForExistence(timeout: 10))
        app.buttons["report-done"].tap()

        back(app)
        openLibrary(app, language: "ar")
        XCTAssertTrue(app.staticTexts["سجل المشاهدة"].waitForExistence(timeout: 10))
        element(app, "library-watch-later").tap()
        XCTAssertTrue(element(app, "watch-later-fixture-1").waitForExistence(timeout: 10))
    }
}
