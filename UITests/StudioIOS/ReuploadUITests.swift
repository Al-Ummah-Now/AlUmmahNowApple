import XCTest

/// Upload again for a failed upload, on fixtures, from the real Studio shell: the failed video's Upload again in the
/// list, what to look for, the warning when the picked file is not the original, the upload going, and the editor's
/// own Upload again. The system pickers are never driven: `-AUNReuploadSamplePick` picks a generated clip of that name.
final class ReuploadUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let failed = "fixture-failed-khutbah"
    private static let titleOnly = "fixture-failed-adhkar"

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
            "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureFailedUploads", "YES",
            "-AUNReuploadSamplePick", "VID_20261206_1142.mp4",
            // The fixture upload holds at its first chunk, so the frames catch it going; it stops after a while.
            "-AUNFixtureStalledUploads", "YES", "-AUNUploadStallSeconds", "20",
        ]
        app.launch()
        return app
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func failedTab(_ app: XCUIApplication, content: String) {
        app.openStudioTab(named: content)
        let failed = app.buttons["status-failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 20))
        failed.tap()
    }

    @MainActor
    func testUploadAgainEnglish() { walk("en", content: "Content", lookFor: "khutbah-2026-12-06.mp4") }

    @MainActor
    func testUploadAgainArabic() { walk("ar", content: "المحتوى", lookFor: "khutbah-2026-12-06.mp4") }

    @MainActor
    private func walk(_ language: String, content: String, lookFor: String) {
        let app = launch(language)
        failedTab(app, content: content)
        let again = app.buttons["upload-again-\(Self.failed)"]
        XCTAssertTrue(again.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["upload-again-\(Self.titleOnly)"].exists)
        keep("01-list-upload-again")

        again.tap()
        let name = app.staticTexts["reupload-look-for-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.label.trimmingCharacters(in: CharacterSet(charactersIn: "\u{2066}\u{2069}")), lookFor)
        keep("02-look-for")

        app.buttons["reupload-pick-videos"].firstMatch.tap()
        let mismatch = app.descendants(matching: .any)["reupload-mismatch"]
        XCTAssertTrue(mismatch.waitForExistence(timeout: 20))
        keep("03-mismatch-warning")

        let upload = app.buttons["reupload-upload"]
        if !upload.isHittable { app.swipeUp() }
        upload.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reupload-progress"].waitForExistence(timeout: 10))
        sleep(2)
        keep("04-uploading")

        app.buttons["reupload-close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["upload-again-progress-\(Self.failed)"].waitForExistence(timeout: 10))
        keep("05-list-uploading")

        // The editor of the other failed video offers it too.
        app.descendants(matching: .any)["content-card-\(Self.titleOnly)"].firstMatch.tap()
        let banner = app.buttons["edit-upload-again"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        keep("06-editor-upload-again")
        banner.tap()
        XCTAssertTrue(app.staticTexts["reupload-look-for-name"].waitForExistence(timeout: 10))
        keep("07-look-for-title")
        app.buttons["reupload-close"].tap()

        // The held upload stops: Retry in the list's sheet.
        let stopped = app.buttons["upload-again-\(Self.failed)"]
        XCTAssertTrue(stopped.waitForExistence(timeout: 90))
        stopped.tap()
        let retry = app.buttons["reupload-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 90))
        keep("08-stopped-retry")
    }
}
