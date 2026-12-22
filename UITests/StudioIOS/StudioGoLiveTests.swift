import XCTest

/// Going live on fixtures, with a stand-in for the camera. English and Arabic.
final class StudioGoLiveTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES",
            ] + extra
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
    func testFromTheFormToTheRecording() {
        for language in ["en", "ar"] {
            let app = launch(language)
            app.openLive(language, card: "create-live")
            XCTAssertTrue(app.live("live-close").waitForExistence(timeout: 15))
            // Without a title nothing starts.
            app.tapLive("live-go")
            XCTAssertTrue(app.live("live-title-missing").waitForExistence(timeout: 5))
            app.typeLiveTitle(language)
            XCTAssertFalse(app.live("live-title-missing").exists)
            app.tapLive("live-go")
            XCTAssertTrue(app.live("live-end").waitForExistence(timeout: 20))
            XCTAssertTrue(app.live("live-viewers").waitForExistence(timeout: 15))
            // On air the page cannot be closed by accident, and End stream is on the far side of the time.
            XCTAssertFalse(app.live("live-close").exists)
            let end = app.live("live-end").frame.midX
            let time = app.live("live-time").frame.midX
            if language == "ar" { XCTAssertLessThan(end, time) } else { XCTAssertGreaterThan(end, time) }

            let mute = app.buttons["live-mute"]
            XCTAssertEqual(mute.label, language == "ar" ? "كتم" : "Mute")
            mute.tap()
            XCTAssertTrue(mute.wait(for: \.label, toEqual: language == "ar" ? "إلغاء الكتم" : "Unmute", timeout: 5))

            app.tapLive("live-end")
            XCTAssertTrue(app.buttons["live-end-stay"].waitForExistence(timeout: 5))
            app.buttons["live-end-stay"].tap()
            XCTAssertTrue(app.live("live-end").waitForExistence(timeout: 5))
            app.tapLive("live-end")
            app.buttons["live-end-confirm"].tap()
            XCTAssertTrue(app.live("live-recording").waitForExistence(timeout: 20))
            keep("live-ended-\(language)")
            app.tapLive("live-done")
            XCTAssertTrue(app.buttons["create-live"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testTheStreamKeyIsHiddenUntilAskedFor() {
        for (language, hidden) in [("en", "Hidden"), ("ar", "مخفي")] {
            let app = launch(language)
            app.openLive(language, card: "create-encoder")
            app.typeLiveTitle(language)
            app.tapLive("live-encoder-get")
            let key = app.live("live-key")
            XCTAssertTrue(key.waitForExistence(timeout: 15))
            XCTAssertEqual(key.value as? String, hidden)
            XCTAssertEqual(app.live("live-server").value as? String, "rtmp://live.example.test/live")
            app.tapLive("live-key-show")
            XCTAssertEqual(key.value as? String, "fixture-stream-key")
            app.tapLive("live-key-show")
            XCTAssertEqual(key.value as? String, hidden)
            keep("live-encoder-\(language)")
            app.terminate()
        }
    }

    @MainActor
    func testUsedHoursAreSaidBeforeAnythingOpens() {
        for (language, text) in [
            ("en", "This month’s live streaming hours are used. They renew on the 1st."),
            ("ar", "انتهت ساعات البث المباشر لهذا الشهر، وتتجدد في اليوم الأول من الشهر."),
        ] {
            let app = launch(language, extra: ["-AUNFixtureLive", "hoursUsed"])
            app.openStudioTab(named: language == "ar" ? "إنشاء" : "Create")
            let problem = app.live("live-problem")
            XCTAssertTrue(problem.waitForExistence(timeout: 15))
            XCTAssertTrue(problem.label.contains(text), problem.label)
            XCTAssertFalse(app.buttons["create-live"].isEnabled)
            XCTAssertFalse(app.buttons["create-encoder"].isEnabled)
            XCTAssertTrue(app.buttons["create-upload"].isEnabled)
            app.terminate()
        }
    }
}
