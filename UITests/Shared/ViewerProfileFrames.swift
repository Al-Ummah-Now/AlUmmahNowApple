#if os(iOS) || os(macOS)
    import XCTest

    final class ViewerProfileFrames: XCTestCase {
        @MainActor func testProfilePhoto() throws {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil)
            continueAfterFailure = false
            for language in ["en", "ar"] {
                for theme in ["dark", "light"] {
                    let app = XCUIApplication()
                    app.launchArguments = [
                        "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language,
                        "-AUNTheme", theme, "-AUNWindowHeight", "840", "-AUNWatchWindowHeight", "840", "-AUNWindowWidth", "1280",
                    ]
                    app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
                    app.launch()
                    #if os(macOS)
                        if !app.windows.firstMatch.waitForExistence(timeout: 3) {
                            app.typeKey("n", modifierFlags: .command)
                        }
                    #endif
                    let button = app.buttons["account-button"].firstMatch
                    XCTAssertTrue(button.waitForExistence(timeout: 30))
                    capture(app, "\(language)-\(theme)-account")
                    #if os(macOS)
                        button.click()
                    #else
                        button.tap()
                    #endif
                    XCTAssertTrue(app.buttons["account-sign-out"].waitForExistence(timeout: 20))
                    capture(app, "\(language)-\(theme)-menu")
                    app.terminate()
                }
            }
        }

        @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
            #if os(macOS)
                let window = app.windows.firstMatch
                let shot = window.screenshot()
                XCTAssertGreaterThanOrEqual(window.frame.width, 1280)
                XCTAssertGreaterThanOrEqual(window.frame.height, 800)
                XCTAssertEqual(shot.image.representations.first?.pixelsWide, Int(window.frame.width * 2))
            #else
                let shot = XCUIScreen.main.screenshot()
            #endif
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
#endif
