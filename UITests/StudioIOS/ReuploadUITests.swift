import XCTest

/// Upload again for a failed upload, on fixtures, from the real Studio shell: the failed video's Upload again in the
/// list, what to look for, the warning when the picked file is not the original, the upload going, and the editor's
/// own Upload again. The system pickers are never driven: `-AUNReuploadSamplePick` picks a 512 MB file of that name.
/// The flow runs in Arabic; the review frames run with `AUN_FRAME_THEMES` (for example `dark,light`) in both languages.
final class ReuploadUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let failed = "fixture-failed-khutbah"
    private static let titleOnly = "fixture-failed-adhkar"
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    private func launch(_ language: String, theme: String = "dark", stalls: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
            "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureFailedUploads", "YES",
            "-AUNReuploadSamplePick", "VID_20261206_1142.mp4",
            // Two fifths of the fixture's file arrive and then nothing moves, so the frames catch it going; after a while
            // it says that it waits.
            "-AUNFixtureStalledUploads", stalls ? "YES" : "NO", "-AUNUploadStallSeconds", "15",
        ]
        if !stalls { app.launchArguments += ["-AUNVideoFilters", "status=failed"] }
        app.launch()
        app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(isPad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testBrowseFilesPresentsDocumentPicker() {
        let app = launch("en")
        let open = app.buttons["upload-again-\(Self.failed)"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        app.buttons["reupload-pick-files"].firstMatch.tap()
        // Files can reopen on Recents or Browse. Both belong to the system document picker. The iOS 27.2 simulator
        // starts the picker's service on first use: on a loaded runner its sheet stays blank for 20 s or more before the
        // Recents / Shared / Browse bar appears, so wait for either the browsing root or that bar.
        let picker = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == %@ OR identifier BEGINSWITH %@ OR (elementType == %d AND label IN %@)",
                "Browse View (Picker)", "DOC.browsingRoot ", XCUIElement.ElementType.button.rawValue,
                ["Recents", "Browse"]))
        XCTAssertTrue(picker.firstMatch.waitForExistence(timeout: 45))
    }

    @MainActor
    func testFinishedBackgroundUploadLeavesFailedList() {
        let app = launch("en", stalls: false)
        let row = element(app, "content-card-\(Self.failed)")
        let again = app.buttons["upload-again-\(Self.failed)"]
        XCTAssertTrue(again.waitForExistence(timeout: 20))
        again.tap()
        app.buttons["reupload-pick-videos"].firstMatch.tap()
        let upload = app.buttons["reupload-upload"]
        XCTAssertTrue(upload.waitForExistence(timeout: 10))
        if !upload.isHittable { app.swipeUp() }
        upload.tap()
        app.buttons["reupload-close"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 20), .completed)
        XCTAssertTrue(app.buttons["upload-again-\(Self.titleOnly)"].exists)
    }

    /// Arabic: Upload again from the list, the warning for another file, the upload going, the editor's Upload again,
    /// and what the sheet says once nothing moves.
    @MainActor
    func testArabicUploadAgain() {
        walk("ar", theme: "dark", frames: nil)
    }

    /// Review frames, iPad first on CI: every step in both languages and each theme asked for.
    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] { walk(language, theme: theme, frames: "\(language)-\(theme)") }
        }
    }

    @MainActor
    private func walk(_ language: String, theme: String, frames suffix: String?) {
        let shoot = { (name: String) in if let suffix { self.keep("\(name)-\(suffix)") } }
        let app = launch(language, theme: theme)
        let again = app.buttons["upload-again-\(Self.failed)"]
        XCTAssertTrue(again.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["upload-again-\(Self.titleOnly)"].exists)
        // The row says why the button is there, under the title, which keeps the row's whole width.
        XCTAssertTrue(element(app, "upload-failed-\(Self.failed)").exists)
        shoot("01-list-upload-again")

        again.tap()
        let name = app.staticTexts["reupload-look-for-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.label, "khutbah-2026-12-06.mp4")
        XCTAssertEqual(isPad, app.buttons["reupload-search-folder"].exists, "folder search on iPad only")
        shoot("02-look-for")

        app.buttons["reupload-pick-videos"].firstMatch.tap()
        let mismatch = element(app, "reupload-mismatch")
        XCTAssertTrue(mismatch.waitForExistence(timeout: 20))
        shoot("03-mismatch-warning")

        let upload = app.buttons["reupload-upload"]
        if !upload.isHittable { app.swipeUp() }
        upload.tap()
        XCTAssertTrue(element(app, "reupload-progress").waitForExistence(timeout: 10))
        // Two fifths arrive, then the fixture holds: a percentage above zero.
        let going = app.progressIndicators.matching(identifier: "reupload-upload-percent").matching(
            NSPredicate(format: "value MATCHES %@", ".*[1-9١-٩].*"))
        XCTAssertTrue(going.firstMatch.waitForExistence(timeout: 10))
        shoot("04-uploading")

        app.buttons["reupload-close"].tap()
        XCTAssertTrue(element(app, "upload-again-progress-\(Self.failed)").waitForExistence(timeout: 10))
        shoot("05-list-uploading")

        // The editor of the other failed video offers it too.
        element(app, "content-card-\(Self.titleOnly)").tap()
        let banner = app.buttons["edit-upload-again"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        shoot("06-editor-upload-again")
        banner.tap()
        XCTAssertTrue(app.staticTexts["reupload-look-for-name"].waitForExistence(timeout: 10))
        shoot("07-look-for-title")
        app.buttons["reupload-close"].tap()

        // The held upload waits, and says that it goes on by itself.
        let waiting = language == "ar" ? "بانتظار الإنترنت" : "Waiting for internet"
        let row = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == %@ AND value CONTAINS %@", "upload-again-progress-\(Self.failed)", waiting)
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 90))
        row.tap()
        XCTAssertTrue(element(app, "reupload-state").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["reupload-retry"].exists)
        shoot("08-waiting")
        app.terminate()
    }
}
