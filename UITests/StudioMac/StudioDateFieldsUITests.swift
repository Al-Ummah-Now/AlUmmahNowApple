import XCTest

/// Every date field of Studio on the Mac, in both languages. The review frames run with `AUN_FRAME_THEMES`.
final class StudioDateFieldsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ section: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNSampleVideos", "1", "-AUNLanguage", language,
            "-AUNTheme", "dark", "-ApplePersistenceIgnoreState", "YES", "-AUNStudioSection", section,
        ]
        app.launch()
        return app
    }

    @MainActor
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func reveal(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let element = part(app, id)
        let page = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        for _ in 0..<16 where !(element.exists && element.isHittable) { page.scroll(byDeltaX: 0, deltaY: -200) }
        return element
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "frame_mac_dates-\(name)-dark"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func openBulkSchedule(_ language: String) -> XCUIApplication {
        let app = launch(language, "content")
        let row = part(app, "video-fixture-content-1")
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        row.click()
        let schedule = app.buttons["bulk-schedule"].firstMatch
        XCTAssertTrue(schedule.waitForExistence(timeout: 10))
        schedule.click()
        XCTAssertTrue(part(app, "bulk-schedule-start").waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    func testSeveralVideosAreScheduled() {
        let app = openBulkSchedule("ar")
        let apply = app.buttons["bulk-schedule-apply"].firstMatch
        apply.click()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 15))
    }

    @MainActor
    func testReviewFrames() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for language in ["en", "ar"] {
            var app = openBulkSchedule(language)
            keep(app, "bulkSchedule-\(language)")
            app.terminate()

            app = launch(language, "analytics")
            XCTAssertTrue(part(app, "range-custom").waitForExistence(timeout: 30))
            part(app, "range-custom").click()
            XCTAssertTrue(part(app, "analytics-from").waitForExistence(timeout: 10))
            keep(app, "analytics-\(language)")
            app.terminate()

            app = launch(language, "upload")
            XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
            reveal("upload-schedule", in: app).click()
            _ = reveal("upload-publish-at", in: app)
            keep(app, "upload-\(language)")
            app.terminate()

            app = launch(language, "live")
            XCTAssertTrue(part(app, "live-more").waitForExistence(timeout: 30))
            part(app, "live-more").click()
            reveal("live-start", in: app).click()
            keep(app, "live-\(language)")
            app.terminate()
        }
    }
}
