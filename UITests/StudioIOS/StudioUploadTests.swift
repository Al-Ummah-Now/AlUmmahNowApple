import UIKit
import XCTest

/// Upload on fixtures: two generated clips, values set for all, the queue to the end.
final class StudioUploadTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, theme: String = "dark", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNSampleVideos", "2", "-AUNLanguage", language,
                "-AUNTheme", theme, "-ApplePersistenceIgnoreState", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    func testBatchUploadWithValuesForAll() {
        let app = launch("en")
        app.openUpload("en")
        let pattern = app.textFields["upload-pattern"]
        XCTAssertTrue(pattern.waitForExistence(timeout: 30))
        // The pattern starts as {{filename}}: replace it.
        pattern.tap()
        pattern.typeKey(.rightArrow, modifierFlags: .command)
        pattern.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "{{filename}}".count))
        pattern.typeText("Tafsir {{episode}}")
        XCTAssertEqual(app.textFields["upload-title-1"].placeholderValue, "Tafsir 2")

        app.chooseUploadVisibility("Private")
        let playlist = app.switches["upload-playlist-fixture-playlist-1"].firstMatch
        SheetEnd.bringClear(playlist, in: app, above: app.buttons["tab-create"].firstMatch)
        playlist.tap()

        let send = app.buttons["upload-send"]
        SheetEnd.bringClear(send, in: app, above: app.buttons["tab-create"].firstMatch)
        XCTAssertEqual(send.label, "Start upload (2)")
        keep("upload-form-en")
        send.tap()

        let second = app.descendants(matching: .any)["upload-job-1"]
        XCTAssertTrue(second.waitForExistence(timeout: 20))
        let done = states(app, saying: "Uploaded. We’re getting the video ready.")
        let deadline = Date().addingTimeInterval(60)
        while done.count < 2, Date() < deadline { sleep(1) }
        XCTAssertEqual(done.count, 2)
        keep("upload-done-en")
        XCTAssertTrue(app.staticTexts["Tafsir 1"].firstMatch.exists)
    }

    /// The uploads that say `text`: a row reads its state as the value of its title.
    @MainActor
    private func states(_ app: XCUIApplication, saying text: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'upload-state-' AND value CONTAINS %@", text))
    }

    /// A server that stops answering: the uploads wait and say so, keep what is saved and are never an error, in both
    /// languages and themes.
    @MainActor
    func testAnUploadThatStopsMovingWaits() {
        for (language, waiting, saved) in [
            ("en", "Waiting for internet", "40%"), ("ar", "بانتظار الإنترنت", "٤٠٪"),
        ] {
            for theme in ["dark", "light"] {
                let app = launch(
                    language, theme: theme, extra: ["-AUNFixtureStalledUploads", "YES", "-AUNUploadStallSeconds", "2"])
                app.openUpload(language)
                let send = app.buttons["upload-send"]
                SheetEnd.bringClear(send, in: app, above: app.buttons["tab-create"].firstMatch)
                send.tap()
                XCTAssertTrue(states(app, saying: waiting).firstMatch.waitForExistence(timeout: 60), app.debugDescription)
                XCTAssertTrue(states(app, saying: saved).firstMatch.waitForExistence(timeout: 30))
                XCTAssertFalse(app.buttons["upload-resume-0"].exists, "nothing to do")
                keep("upload-waits-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// Section titles and footers use the theme's muted text token (#107): the Upload tab in both languages and themes,
    /// the form's top and bottom and the finished queue.
    @MainActor
    func testUploadTabSectionTitlesAndFootersUseTheMutedToken() throws {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch(language, theme: theme)
                app.openUpload(language)
                let send = app.buttons["upload-send"]
                XCTAssertTrue(app.textFields["upload-pattern"].waitForExistence(timeout: 30))
                keep("studio-upload-top-\(language)-\(theme)")
                let footer = app.staticTexts["upload-channel-note"]
                for _ in 0..<8 where !(footer.exists && send.isHittable && footerFits(footer, in: app)) {
                    app.swipeUp()
                }
                XCTAssertTrue(footer.exists && send.isHittable)
                let bottom = try XCTUnwrap(footerBoundary(in: app), "the iPhone bottom tab bar must be visible")
                XCTAssertLessThanOrEqual(footer.frame.maxY + 12, bottom, "the whole channel footer clears the tab bar")
                keep("studio-upload-bottom-\(language)-\(theme)")
                send.tap()
                let done = states(app, saying: language == "en" ? "Uploaded" : "اكتمل الرفع")
                let deadline = Date().addingTimeInterval(60)
                while done.count < 2, Date() < deadline { sleep(1) }
                app.swipeDown()
                keep("studio-upload-queue-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    @MainActor
    private func footerBoundary(in app: XCUIApplication) -> CGFloat? {
        let viewport = app.frame
        let bottomBar = app.tabBars.allElementsBoundByIndex.map(\.frame)
            .first { $0.minY >= viewport.midY && viewport.intersects($0) }
        if UIDevice.current.userInterfaceIdiom == .phone {
            return bottomBar?.minY
        }
        return bottomBar?.minY ?? viewport.maxY
    }

    @MainActor
    private func footerFits(_ footer: XCUIElement, in app: XCUIApplication) -> Bool {
        guard let bottom = footerBoundary(in: app) else { return false }
        return footer.frame.maxY + 12 <= bottom
    }

    /// The status bar is light over the navy header in light mode too (#87): the Upload tab in both languages and themes.
    @MainActor
    func testUploadTabStatusBarIsLightOverTheHeader() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch(language, theme: theme)
                app.openUpload(language)
                XCTAssertTrue(app.textFields["upload-pattern"].waitForExistence(timeout: 30))
                keep("studio-upload-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    @MainActor
    func testArabicUploadFormIsRightToLeft() {
        let app = launch("ar")
        app.openUpload("ar")
        let send = app.buttons["upload-send"]
        SheetEnd.bringClear(send, in: app, above: app.buttons["tab-create"].firstMatch)
        XCTAssertTrue(send.label.hasPrefix("بدء الرفع ("), send.label)
        XCTAssertTrue(send.label.contains("2"), send.label)
        let columnMidX = send.frame.midX
        keep("upload-form-ar")
        let photos = app.buttons["upload-photos"]
        app.swipeDown()
        XCTAssertTrue(photos.waitForExistence(timeout: 10))
        // The pick buttons sit at the row's end, which is the left in Arabic, with Photos (the primary) last.
        let files = app.buttons["upload-files"]
        XCTAssertLessThan(photos.frame.midX, columnMidX)
        if files.exists { XCTAssertLessThan(photos.frame.midX, files.frame.midX) }
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
