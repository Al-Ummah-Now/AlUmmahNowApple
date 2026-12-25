import XCTest

/// Review frames of Create and Go live (not in the store set).
extension StoreScreenshots {
    @MainActor
    func testGoLiveScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                func shoot(_ app: XCUIApplication, _ index: Int, _ name: String) {
                    StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: index, name: name))
                }

                let app = launch(language, theme, scrollTo: nil)
                open(app, tab: language == "ar" ? "إنشاء" : "Create")
                XCTAssertTrue(app.live("live-streams").waitForExistence(timeout: 15))
                shoot(app, 30, "create")
                app.buttons["create-live"].firstMatch.tap()
                app.typeLiveTitle(language)
                shoot(app, 31, "live-setup")
                app.tapLive("live-go")
                XCTAssertTrue(app.live("live-end").waitForExistence(timeout: 20))
                app.waitForLiveNumbersAndChat(language)
                shoot(app, 32, "live-on-air")
                // On iPad the chat is open beside the picture already, and the button closes it.
                if UIDevice.current.userInterfaceIdiom == .phone {
                    app.tapLive("live-chat-button")
                    XCTAssertTrue(app.live("live-chat-field").waitForExistence(timeout: 10))
                    shoot(app, 33, "live-chat")
                }
                app.terminate()

                let ending = launch(language, theme, scrollTo: nil)
                ending.goLiveFromThisDevice(language)
                ending.waitForLiveNumbersAndChat(language)
                ending.tapLive("live-end")
                XCTAssertTrue(ending.buttons["live-end-confirm"].waitForExistence(timeout: 10))
                shoot(ending, 34, "live-end")
                ending.buttons["live-end-confirm"].tap()
                XCTAssertTrue(ending.live("live-recording").waitForExistence(timeout: 20))
                shoot(ending, 35, "live-ended")
                ending.terminate()

                let weak = launch(language, theme, scrollTo: nil, extra: ["-AUNFixtureLiveConnection", "weak"])
                weak.goLiveFromThisDevice(language)
                let warning = weak.live("live-connection")
                let text = language == "ar" ? "الاتصال ضعيف" : "Weak connection"
                expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: warning)
                waitForExpectations(timeout: 30)
                weak.waitForLiveNumbersAndChat(language)
                shoot(weak, 36, "live-weak")
                weak.terminate()

                // OBS over RTMP, and over HTTPS.
                for (index, name, mode) in [(37, "live-encoder", "normal"), (40, "live-encoder-https", "encoderHTTPS")] {
                    let encoder = launch(language, theme, scrollTo: nil, extra: ["-AUNFixtureLive", mode])
                    encoder.openLive(language, card: "create-encoder")
                    encoder.typeLiveTitle(language)
                    encoder.tapLive("live-encoder-get")
                    XCTAssertTrue(encoder.live("live-key").waitForExistence(timeout: 15))
                    shoot(encoder, index, name)
                    encoder.terminate()
                }

                let refused = launch(language, theme, scrollTo: nil, extra: ["-AUNFixtureLive", "hoursUsed"])
                open(refused, tab: language == "ar" ? "إنشاء" : "Create")
                XCTAssertTrue(refused.live("live-problem").waitForExistence(timeout: 15))
                shoot(refused, 38, "live-refused")
                refused.terminate()

                let denied = launch(language, theme, scrollTo: nil, extra: ["-AUNFixtureLiveCamera", "denied"])
                denied.openLive(language, card: "create-live")
                XCTAssertTrue(denied.live("live-problem").waitForExistence(timeout: 15))
                shoot(denied, 39, "live-camera-denied")
                denied.terminate()
            }
        }
    }
}
