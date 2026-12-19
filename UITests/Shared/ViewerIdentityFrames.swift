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
                    capture(app, "\(language)-\(theme)-0-header")
                    #if os(macOS)
                        button.click()
                    #else
                        button.tap()
                    #endif
                    let actingAs = app.buttons["acting-as"].firstMatch
                    XCTAssertTrue(actingAs.waitForExistence(timeout: 20))
                    XCTAssertFalse(app.buttons["identity-fixture-channel"].exists, "The Act as list starts closed")
                    capture(app, "\(language)-\(theme)-1-acting-as-closed")
                    activate(actingAs)
                    XCTAssertTrue(app.buttons["identity-fixture-channel-2"].waitForExistence(timeout: 10))
                    XCTAssertTrue(app.buttons["identity-personal"].isSelected)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    capture(app, "\(language)-\(theme)-2-act-as-open")
                    let choice = app.buttons["identity-fixture-channel"].firstMatch
                    activate(choice)
                    let closed = XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "exists == false"), object: app.buttons["identity-fixture-channel-2"])
                    XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed)
                    activate(app.buttons["account-done"].firstMatch)
                    activate(app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch)
                    activate(app.buttons["watch-comments"].firstMatch)
                    let field =
                        app.textViews["comment-field"].firstMatch.exists
                        ? app.textViews["comment-field"].firstMatch : app.textFields["comment-field"].firstMatch
                    activate(field)
                    let avatar = app.descendants(matching: .any)["acting-avatar"].firstMatch
                    XCTAssertTrue(avatar.waitForExistence(timeout: 10))
                    // The channel's name is isolated (U+2068 … U+2069) inside the sentence, as every name is.
                    let label = avatar.label.filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
                    XCTAssertEqual(label, language == "en" ? "Acting as Al Ummah Now" : "تتفاعل باسم الأمة الآن")
                    #if os(macOS)
                        let message = language == "en" ? "Beautiful!" : "رائع!"
                    #else
                        let message = language == "en" ? "Thank you for this reminder." : "شكرًا على هذه التذكرة."
                    #endif
                    field.typeText(message)
                    capture(app, "\(language)-\(theme)-3-comment-box-as-channel")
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
                    let menu = app.descendants(matching: .any)["comment-menu-mine-1"].firstMatch
                    activate(menu)
                    let edit = app.descendants(matching: .any)["comment-edit-mine-1"].firstMatch
                    XCTAssertTrue(edit.waitForExistence(timeout: 10))
                    XCTAssertTrue(app.descendants(matching: .any)["comment-delete-mine-1"].firstMatch.exists)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    capture(app, "\(language)-\(theme)-4-channel-comment-menu", screen: true)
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

        /// `screen` takes the whole display on the Mac, where an open menu is a window of its own.
        @MainActor private func capture(_ app: XCUIApplication, _ name: String, screen: Bool = false) {
            #if os(macOS)
                let window = app.windows.firstMatch
                if screen {
                    keep(XCUIScreen.main.screenshot(), name)
                    return
                }
                let shot = window.screenshot()
                XCTAssertGreaterThanOrEqual(window.frame.width, 1280)
                XCTAssertGreaterThanOrEqual(window.frame.height, 800)
                XCTAssertEqual(shot.image.representations.first?.pixelsWide, Int(window.frame.width * 2))
            #else
                let shot = XCUIScreen.main.screenshot()
            #endif
            keep(shot, name)
        }

        @MainActor private func keep(_ shot: XCUIScreenshot, _ name: String) {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
#endif
