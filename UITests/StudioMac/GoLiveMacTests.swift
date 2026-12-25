import XCTest

extension XCUIApplication {
    @MainActor
    func live(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    func openLive() {
        let section = descendants(matching: .any)["section-live"]
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        section.click()
        XCTAssertTrue(textFields["live-title"].waitForExistence(timeout: 15))
    }

    @MainActor
    func typeLiveTitle(_ language: String) {
        let title = textFields["live-title"].firstMatch
        title.click()
        title.typeText(language == "ar" ? "أذكار المساء" : "Evening adhkar")
    }

    /// The camera is off until it is asked for.
    @MainActor
    func turnOnLiveCamera() {
        let button = buttons["live-camera-on"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertFalse(buttons["live-go"].firstMatch.isEnabled)
        button.click()
        XCTAssertTrue(live("live-camera").waitForExistence(timeout: 10))
    }

    @MainActor
    func goLiveFromThisMac(_ language: String) {
        openLive()
        turnOnLiveCamera()
        typeLiveTitle(language)
        buttons["live-go"].firstMatch.click()
        XCTAssertTrue(buttons["live-end"].waitForExistence(timeout: 20), "never went on air")
        XCTAssertTrue(live("live-viewers").waitForExistence(timeout: 15))
    }

    /// The form's second choice: OBS or another encoder.
    @MainActor
    func chooseEncoder(_ language: String) {
        let label = language == "ar" ? "\u{200F}OBS أو برنامج بث" : "OBS or encoder"
        let choice = radioButtons[label].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        choice.click()
    }
}

/// Going live on the Mac, on fixtures with a stand-in for the camera. English and Arabic.
final class GoLiveMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language,
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        return app
    }

    @MainActor
    func testFromTheFormToTheRecording() {
        for language in ["en", "ar"] {
            let app = launch(language)
            app.goLiveFromThisMac(language)
            // The stream goes on while another section is open.
            app.descendants(matching: .any)["section-content"].click()
            app.descendants(matching: .any)["section-live"].click()
            XCTAssertTrue(app.buttons["live-end"].waitForExistence(timeout: 10))

            app.buttons["live-end"].click()
            XCTAssertTrue(app.buttons["live-end-stay"].waitForExistence(timeout: 5))
            app.buttons["live-end-stay"].click()
            app.buttons["live-end"].click()
            app.buttons["live-end-confirm"].click()
            XCTAssertTrue(app.live("live-recording").waitForExistence(timeout: 20))
            app.terminate()
        }
    }

    @MainActor
    func testTheStreamKeyIsHiddenUntilAskedFor() {
        for (language, hidden) in [("en", "Hidden"), ("ar", "مخفي")] {
            let app = launch(language)
            app.openLive()
            app.typeLiveTitle(language)
            app.chooseEncoder(language)
            app.buttons["live-encoder-get"].click()
            let key = app.live("live-key")
            XCTAssertTrue(key.waitForExistence(timeout: 15))
            XCTAssertEqual(key.value as? String, hidden)
            app.buttons["live-key-show"].click()
            XCTAssertEqual(key.value as? String, "fixture-stream-key")
            app.terminate()
        }
    }
}

/// Review frames of the Mac's Live page (not in the store set).
extension StoreScreenshots {
    @MainActor
    func testGoLiveScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        // The window bottom is a crop (UITests/Shared/FrameEdges.swift). On air it falls below the chat's field; the form
        // ends between two streams of the list (to 712 and from 728), and with the refusal above Go live between the
        // list's title and its first stream (to 701 and from 717).
        let height: CGFloat = 780
        let formHeight: CGFloat = 720
        // With the note above Go live the streams sit lower (the first to 749, the second from 765).
        let cameraOffHeight: CGFloat = 757
        let refusedHeight: CGFloat = 709
        let encoderHeight: CGFloat = 1020
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                func shoot(_ app: XCUIApplication, _ index: Int, _ name: String) {
                    StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: index, name: name))
                }

                let off = launch(language, theme, height: cameraOffHeight)
                off.openLive()
                off.typeLiveTitle(language)
                shoot(off, 38, "live-camera-off")
                off.terminate()

                let setup = launch(language, theme, height: formHeight)
                setup.openLive()
                setup.typeLiveTitle(language)
                setup.turnOnLiveCamera()
                shoot(setup, 30, "live-setup")
                setup.terminate()

                let app = launch(language, theme, height: height)
                app.goLiveFromThisMac(language)
                shoot(app, 31, "live-on-air")
                app.buttons["live-end"].click()
                XCTAssertTrue(app.buttons["live-end-confirm"].waitForExistence(timeout: 10))
                shoot(app, 32, "live-end")
                app.buttons["live-end-confirm"].click()
                XCTAssertTrue(app.live("live-recording").waitForExistence(timeout: 20))
                shoot(app, 33, "live-ended")
                app.terminate()

                // OBS over RTMP, and over HTTPS.
                for (index, name, mode) in [(34, "live-encoder", "normal"), (37, "live-encoder-https", "encoderHTTPS")] {
                    let encoder = launch(language, theme, height: encoderHeight, extra: ["-AUNFixtureLive", mode])
                    encoder.openLive()
                    encoder.typeLiveTitle(language)
                    encoder.chooseEncoder(language)
                    encoder.buttons["live-encoder-get"].click()
                    XCTAssertTrue(encoder.live("live-key").waitForExistence(timeout: 15))
                    shoot(encoder, index, name)
                    encoder.terminate()
                }

                let weak = launch(language, theme, height: height, extra: ["-AUNFixtureLiveConnection", "weak"])
                weak.goLiveFromThisMac(language)
                XCTAssertTrue(weak.live("live-connection").waitForExistence(timeout: 30))
                shoot(weak, 35, "live-weak")
                weak.terminate()

                let refused = launch(language, theme, height: refusedHeight, extra: ["-AUNFixtureLive", "hoursUsed"])
                refused.openLive()
                XCTAssertTrue(refused.live("live-problem").waitForExistence(timeout: 15))
                shoot(refused, 36, "live-refused")
                refused.terminate()
            }
        }
    }
}
