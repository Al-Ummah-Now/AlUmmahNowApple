#if os(iOS) || os(macOS)
    import XCTest

    final class ViewerIdentityFrames: XCTestCase {
        @MainActor func testActAsChannel() throws {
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
                    let choice = app.buttons["identity-fixture-channel"].firstMatch
                    activate(choice)
                    XCTAssertTrue(choice.isSelected)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    capture(app, "\(language)-\(theme)-selected")
                    activate(app.buttons["account-done"].firstMatch)
                    activate(app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch)
                    activate(app.buttons["watch-comments"].firstMatch)
                    let field =
                        app.textViews["comment-field"].firstMatch.exists
                        ? app.textViews["comment-field"].firstMatch : app.textFields["comment-field"].firstMatch
                    activate(field)
                    #if os(macOS)
                        let message = language == "en" ? "Beautiful!" : "رائع!"
                    #else
                        let message = language == "en" ? "Thank you for this reminder." : "شكرًا على هذه التذكرة."
                    #endif
                    field.typeText(message)
                    activate(app.buttons["comment-send"].firstMatch)
                    let accept = app.buttons["terms-accept"].firstMatch
                    if accept.waitForExistence(timeout: 4) { activate(accept) }
                    let posted = app.staticTexts["comment-text-mine-1"].firstMatch
                    XCTAssertTrue(posted.waitForExistence(timeout: 15))
                    #if os(macOS)
                        XCTAssertEqual(posted.value as? String, message)
                    #else
                        XCTAssertEqual(posted.label, message)
                        for _ in 0..<4 where !posted.isHittable { app.swipeUp(velocity: .slow) }
                    #endif
                    capture(app, "\(language)-\(theme)-channel-comment")
                    app.terminate()
                }
            }
        }

        @MainActor private func activate(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 20))
            #if os(macOS)
                element.click()
            #else
                element.tap()
            #endif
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
